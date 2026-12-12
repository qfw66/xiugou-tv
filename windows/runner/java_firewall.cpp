#include "java_firewall.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <wincrypt.h>
#include <objbase.h>

#include <algorithm>
#include <cwctype>
#include <deque>
#include <functional>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using Result = flutter::MethodResult<Value>;
constexpr UINT kReply = WM_APP + 0x637;
constexpr size_t kOutputLimit = 2 * 1024 * 1024;

class Handle {
 public:
  explicit Handle(HANDLE value = nullptr) : value_(value) {}
  ~Handle() { reset(); }
  void reset() {
    if (value_ && value_ != INVALID_HANDLE_VALUE) CloseHandle(value_);
    value_ = nullptr;
  }
  HANDLE get() const { return value_; }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
 private:
  HANDLE value_;
};

template <typename T>
const T* Field(const Map& map, const char* key) {
  const auto found = map.find(Value(key));
  return found == map.end() ? nullptr : std::get_if<T>(&found->second);
}
int64_t Integer(const Map& map, const char* key) {
  if (const auto* value = Field<int32_t>(map, key)) return *value;
  if (const auto* value = Field<int64_t>(map, key)) return *value;
  return 0;
}
std::wstring Wide(const std::string& text) {
  if (text.empty()) return {};
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
      static_cast<int>(text.size()), nullptr, 0);
  if (!size) return {};
  std::wstring output(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
      static_cast<int>(text.size()), output.data(), size);
  return output;
}
std::string Utf8(const std::wstring& text) {
  if (text.empty()) return {};
  const int size = WideCharToMultiByte(CP_UTF8, 0, text.data(),
      static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
  std::string output(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
      output.data(), size, nullptr, nullptr);
  return output;
}
std::wstring Normalize(std::wstring path) {
  std::replace(path.begin(), path.end(), L'/', L'\\');
  if (path.rfind(L"\\\\?\\", 0) == 0) path.erase(0, 4);
  if (path.size() < 4 || !iswalpha(path[0]) || path[1] != L':' ||
      path[2] != L'\\' || path.find_first_of(L"*?\"\r\n") != std::wstring::npos ||
      path.find(L'\0') != std::wstring::npos) return {};
  const DWORD size = GetFullPathNameW(path.c_str(), 0, nullptr, nullptr);
  if (!size || size > 32768) return {};
  std::wstring full(size, L'\0');
  const DWORD written = GetFullPathNameW(path.c_str(), size, full.data(), nullptr);
  if (!written || written >= size) return {};
  full.resize(written);
  std::transform(full.begin(), full.end(), full.begin(),
      [](wchar_t ch) { return static_cast<wchar_t>(towlower(ch)); });
  if (full.size() < 9 || full.substr(full.find_last_of(L'\\') + 1) != L"java.exe") return {};
  return full;
}
std::wstring CanonicalJava(const std::wstring& path) {
  if (Normalize(path).empty()) return {};
  Handle file(CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
  if (file.get() == INVALID_HANDLE_VALUE) return {};
  std::wstring output(32768, L'\0');
  const DWORD length = GetFinalPathNameByHandleW(file.get(), output.data(),
      static_cast<DWORD>(output.size()), FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
  if (!length || length >= output.size()) return {};
  output.resize(length);
  if (output.rfind(L"\\\\?\\", 0) == 0) output.erase(0, 4);
  return Normalize(output).empty() ? std::wstring() : output;
}
std::wstring ProcessJava(DWORD process_id) {
  Handle process(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id));
  if (!process.get() || WaitForSingleObject(process.get(), 0) == WAIT_OBJECT_0) return {};
  std::wstring path(32768, L'\0');
  DWORD size = static_cast<DWORD>(path.size());
  if (!QueryFullProcessImageNameW(process.get(), 0, path.data(), &size)) return {};
  path.resize(size);
  return CanonicalJava(path);
}
std::wstring Base64(const BYTE* bytes, DWORD length) {
  DWORD size = 0;
  if (!CryptBinaryToStringW(bytes, length, CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF,
      nullptr, &size)) return {};
  std::wstring output(size, L'\0');
  if (!CryptBinaryToStringW(bytes, length, CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF,
      output.data(), &size)) return {};
  output.resize(size && output[size - 1] == L'\0' ? size - 1 : size);
  return output;
}
std::wstring Encoded(const std::wstring& script) {
  return Base64(reinterpret_cast<const BYTE*>(script.data()),
      static_cast<DWORD>(script.size() * sizeof(wchar_t)));
}
std::wstring PsLiteral(const std::wstring& text) {
  std::wstring output = L"'";
  for (wchar_t ch : text) { output += ch; if (ch == L'\'') output += L'\''; }
  return output + L"'";
}
std::wstring Guid() {
  GUID id{};
  if (FAILED(CoCreateGuid(&id))) return {};
  wchar_t text[40]{};
  StringFromGUID2(id, text, 40);
  return text;
}
Value Status(const char* status, const char* detail = "") {
  return Value(Map{{Value("status"), Value(status)}, {Value("detail"), Value(detail)}});
}

// NetSecurity queries ActiveStore with policy provenance. Only enabled, fully
// enforced program-specific blocks on a currently enabled profile are returned.
// Fingerprints include the complete original rule plus every associated filter.
const wchar_t* kCommon = LR"PS(
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
function Emit($value) { [Console]::WriteLine('XIUGOU_FIREWALL_JSON:' + ($value | ConvertTo-Json -Compress -Depth 12)) }
function Normalize-App([string]$value) {
  if ([string]::IsNullOrEmpty($value)) { return '' }
  $value = [Environment]::ExpandEnvironmentVariables($value).Replace('/', '\')
  if ($value.StartsWith('\\?\')) { $value = $value.Substring(4) }
  if ($value -notmatch '^[A-Za-z]:\\' -or $value.IndexOfAny([char[]]'*?"') -ge 0) { return '' }
  $value = [IO.Path]::GetFullPath($value)
  if ([IO.Path]::GetFileName($value) -ine 'java.exe') { return '' }
  return $value.ToLowerInvariant()
}
function Hash-Text([string]$text) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text)))).Replace('-', '').ToLowerInvariant() }
  finally { $sha.Dispose() }
}
function Target-Token {
  if ((Normalize-App $target) -eq '' -or !(Test-Path -LiteralPath $target -PathType Leaf)) { throw 'STALE_TARGET' }
  $file = Get-Item -LiteralPath $target
  $hash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash + '|' +
    $file.Length + '|' + $file.CreationTimeUtc.Ticks + '|' + $file.LastWriteTimeUtc.Ticks
  if ($targetPid -gt 0) {
    $process = Get-Process -Id $targetPid -ErrorAction Stop
    if ((Normalize-App $process.Path) -ne (Normalize-App $target)) { throw 'STALE_TARGET' }
    return "$hash|$targetPid|$($process.StartTime.ToUniversalTime().ToFileTimeUtc())"
  }
  return "$hash|0"
}
function Get-Snapshot {
  Import-Module NetSecurity -ErrorAction Stop
  $fw = New-Object -ComObject HNetCfg.FwPolicy2
  try { $active = [int]$fw.CurrentProfileTypes; $restricted = ([int]$fw.LocalPolicyModifyState -ne 0) }
  finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($fw) }
  $mask = 0
  foreach ($profile in @(Get-NetFirewallProfile -PolicyStore ActiveStore)) {
    $bit = switch ([string]$profile.Name) { 'Domain' {1} 'Private' {2} 'Public' {4} default {0} }
    if (($active -band $bit) -ne 0 -and [string]$profile.Enabled -eq 'True') {
      $mask = $mask -bor $bit
      if ([string]$profile.AllowLocalFirewallRules -eq 'False' -or [string]$profile.AllowInboundRules -eq 'False') { $restricted = $true }
    }
  }
  $items = @()
  foreach ($rule in @(Get-NetFirewallRule -PolicyStore ActiveStore -TracePolicyStore -Enabled True -Action Block)) {
    if ($mask -eq 0 -or ([string]$rule.Profile -ne 'Any' -and ([int]$rule.Profile -band $mask) -eq 0) -or [string]$rule.EnforcementStatus -ne 'Enforced') { continue }
    $app = $rule | Get-NetFirewallApplicationFilter
    if ((Normalize-App $app.Program) -ne (Normalize-App $target)) { continue }
    $port = $rule | Get-NetFirewallPortFilter
    $address = $rule | Get-NetFirewallAddressFilter
    $iface = $rule | Get-NetFirewallInterfaceFilter
    $ifaceType = $rule | Get-NetFirewallInterfaceTypeFilter
    $service = $rule | Get-NetFirewallServiceFilter
    $security = $rule | Get-NetFirewallSecurityFilter
    # Drop CIM transport metadata; retain every actual property (including
    # security, package, service, protocol, ICMP, interface and edge traversal).
    $omit = @('CimClass','CimInstanceProperties','CimSystemProperties','PSComputerName')
    $backup = [ordered]@{
      rule = ($rule | Select-Object * -ExcludeProperty $omit)
      application = ($app | Select-Object * -ExcludeProperty $omit)
      port = ($port | Select-Object * -ExcludeProperty $omit)
      address = ($address | Select-Object * -ExcludeProperty $omit)
      interface = ($iface | Select-Object * -ExcludeProperty $omit)
      interfaceType = ($ifaceType | Select-Object * -ExcludeProperty $omit)
      service = ($service | Select-Object * -ExcludeProperty $omit)
      security = ($security | Select-Object * -ExcludeProperty $omit)
    }
    $fingerprint = Hash-Text ($backup | ConvertTo-Json -Compress -Depth 12)
    $items += [pscustomobject][ordered]@{
      name = [string]$rule.Name; displayName = [string]$rule.DisplayName
      applicationPath = (Normalize-App $app.Program); fingerprint = $fingerprint
      direction = [string]$rule.Direction; profiles = [string]$rule.Profile
      protocol = [string]$port.Protocol; localPorts = ($port.LocalPort -join ',')
      remotePorts = ($port.RemotePort -join ','); localAddresses = ($address.LocalAddress -join ',')
      remoteAddresses = ($address.RemoteAddress -join ','); interfaces = ($iface.InterfaceAlias -join ',')
      interfaceTypes = ($ifaceType.InterfaceType -join ','); service = [string]$service.Service
      policySourceType = [string]$rule.PolicyStoreSourceType
      enabled = $true; action = 'Block'; effective = $true; backup = $backup
    }
  }
  return [pscustomobject]@{ rules = @($items); policyRestricted = $restricted }
}
function Error-Status($errorRecord) {
  if ([string]$errorRecord -match 'STALE_TARGET') { return 'stale' }
  if ($errorRecord.Exception -is [UnauthorizedAccessException] -or
      $errorRecord.Exception.HResult -eq -2147024891 -or $errorRecord.Exception.NativeErrorCode -eq 5 -or
      [string]$errorRecord.FullyQualifiedErrorId -match 'AccessDenied|UnauthorizedAccess') { return 'noPrivilege' }
  return 'failed'
}
)PS";

// The elevated script is embedded in -EncodedCommand, never a writable .ps1 or
// interpolated command line. The HKLM backup is created BEFORE any rule write.
// Repair changes only Action=Block to Allow; all rule filters/ranges survive.
const wchar_t* kRepair = LR"PS(
$record = 'HKLM:\SOFTWARE\XiugouTV\JavaFirewallRecovery\' + $recordId
$recordDisplay = 'HKEY_LOCAL_MACHINE\SOFTWARE\XiugouTV\JavaFirewallRecovery\' + $recordId
$outcome = @{status='failed'; rollbackRecord=''}
$changed = @()
try {
  $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 10 }
  # Validate the initiating app and Java again AFTER the administrator decision.
  $owner = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
  if (!$owner -or [string]$owner.StartTime.ToUniversalTime().ToFileTimeUtc() -ne $ownerFileTime) { throw 'STALE_TARGET' }
  if ((Target-Token) -cne $approvedToken) { throw 'STALE_TARGET' }
  if ($targetPid -eq 0) {
    $children = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$ownerPid AND Name='java.exe'")
    if ($children.Count -gt 0) { throw 'STALE_TARGET' }
  }
  $snapshot = Get-Snapshot
  $actual = @($snapshot.rules)
  if ($snapshot.policyRestricted -or @($actual | Where-Object {$_.policySourceType -ne 'Local'}).Count -gt 0) {
    $outcome.status = 'policy'
  } elseif ($actual.Count -eq 0) { $outcome.status = 'none' }
  else {
    if ($actual.Count -ne $confirmed.Count) { throw 'STALE_TARGET' }
    foreach ($rule in $actual) {
      $approved = @($confirmed | Where-Object {$_.name -ceq $rule.name -and $_.fingerprint -ceq $rule.fingerprint})
      if ($approved.Count -ne 1) { throw 'STALE_TARGET' }
      $local = @(Get-NetFirewallRule -PolicyStore PersistentStore -Name ([WildcardPattern]::Escape($rule.name)))
      if ($local.Count -ne 1 -or $local[0].Name -cne $rule.name -or [string]$local[0].Action -ne 'Block' -or [string]$local[0].Enabled -ne 'True') { throw 'STALE_TARGET' }
      if ((Normalize-App (($local[0] | Get-NetFirewallApplicationFilter).Program)) -ne (Normalize-App $target)) { throw 'STALE_TARGET' }
    }
    [void](New-Item -Path $record -Force)
    $backup = @{javaPath=$target; targetToken=$approvedToken; createdUtc=[DateTime]::UtcNow.ToString('o'); rules=$actual}
    [void](New-ItemProperty -Path $record -Name BackupClixml -Value ([Management.Automation.PSSerializer]::Serialize($backup, 16)) -PropertyType String -Force)
    [void](New-ItemProperty -Path $record -Name RestoreInstructions -Value 'Administrator: read BackupClixml with PSSerializer.Deserialize; verify the recorded exact Java path and unchanged rule filters; restore Action=Block on only the recorded ChangedRules in PersistentStore. Original rule/filter properties are retained.' -PropertyType String -Force)
    $outcome.rollbackRecord = $recordDisplay
    foreach ($rule in $actual) {
      if ((Target-Token) -cne $approvedToken) { throw 'STALE_TARGET' }
      # A concurrent rule change revokes consent, including changes during UAC.
      $fresh = @((Get-Snapshot).rules | Where-Object {$_.name -ceq $rule.name})
      if ($fresh.Count -ne 1 -or $fresh[0].fingerprint -cne $rule.fingerprint) { throw 'STALE_TARGET' }
      $local = @(Get-NetFirewallRule -PolicyStore PersistentStore -Name ([WildcardPattern]::Escape($rule.name)))
      if ($local.Count -ne 1 -or $local[0].Name -cne $rule.name -or (Normalize-App (($local[0] | Get-NetFirewallApplicationFilter).Program)) -ne (Normalize-App $target)) { throw 'STALE_TARGET' }
      # Record intent first, so a crash immediately after Set still has rollback data.
      $changed += $rule.name
      [void](New-ItemProperty -Path $record -Name ChangedRules -Value ($changed | ConvertTo-Json -Compress) -PropertyType String -Force)
      $local[0] | Set-NetFirewallRule -Action Allow -ErrorAction Stop
    }
    $after = Get-Snapshot
    $outcome.status = if ($after.policyRestricted) {'policy'} elseif (@($after.rules).Count -eq 0) {'repaired'} else {'failed'}
  }
} catch {
  $outcome.status = Error-Status $_
  $outcome.detail = [string]$_.Exception.Message
}
try {
  [void](New-Item -Path $record -Force)
  [void](New-ItemProperty -Path $record -Name Result -Value ($outcome | ConvertTo-Json -Compress) -PropertyType String -Force)
} catch { exit 10 }
if ($outcome.status -eq 'repaired') { exit 0 }
switch ($outcome.status) { 'none' {exit 13} 'policy' {exit 11} 'stale' {exit 12} default {exit 14} }
)PS";

std::string RunPowerShell(const std::wstring& script, DWORD timeout_ms) {
  // Feed the immutable script through stdin. This avoids Windows' 32767-byte
  // command-line limit for the elevated script plus encoded nested command.
  SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  HANDLE out_read = nullptr, out_write = nullptr, in_read = nullptr, in_write = nullptr;
  if (!CreatePipe(&out_read, &out_write, &security, 0)) return {};
  Handle output_read(out_read), output_write(out_write);
  if (!CreatePipe(&in_read, &in_write, &security, 0)) return {};
  Handle input_read(in_read), input_write(in_write);
  SetHandleInformation(out_read, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(in_write, HANDLE_FLAG_INHERIT, 0);
  wchar_t system[MAX_PATH]{};
  if (!GetSystemDirectoryW(system, MAX_PATH)) return {};
  const std::wstring executable = std::wstring(system) + L"\\WindowsPowerShell\\v1.0\\powershell.exe";
  std::wstring command = L"\"" + executable + L"\" -NoLogo -NoProfile -NonInteractive -Command -";
  STARTUPINFOEXW startup{};
  startup.StartupInfo.cb = sizeof(startup);
  startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  startup.StartupInfo.hStdInput = in_read;
  startup.StartupInfo.hStdOutput = out_write;
  startup.StartupInfo.hStdError = out_write;
  SIZE_T attribute_bytes = 0;
  InitializeProcThreadAttributeList(nullptr, 1, 0, &attribute_bytes);
  if (!attribute_bytes) return {};
  std::vector<BYTE> attribute_storage(attribute_bytes);
  startup.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(attribute_storage.data());
  if (!InitializeProcThreadAttributeList(startup.lpAttributeList, 1, 0, &attribute_bytes)) return {};
  HANDLE inherited[] = {in_read, out_write};
  const BOOL handles_set = UpdateProcThreadAttribute(startup.lpAttributeList, 0,
      PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherited, sizeof(inherited), nullptr, nullptr);
  PROCESS_INFORMATION process{};
  const BOOL created = handles_set && CreateProcessW(executable.c_str(), command.data(),
      nullptr, nullptr, TRUE, CREATE_NO_WINDOW | CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT,
      nullptr, nullptr, &startup.StartupInfo, &process);
  DeleteProcThreadAttributeList(startup.lpAttributeList);
  if (!created) return {};
  Handle child(process.hProcess), thread(process.hThread);
  input_read.reset();
  output_write.reset();
  Handle job(CreateJobObjectW(nullptr, nullptr));
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!job.get() || !SetInformationJobObject(job.get(), JobObjectExtendedLimitInformation,
      &limits, sizeof(limits)) || !AssignProcessToJobObject(job.get(), child.get())) {
    TerminateProcess(child.get(), ERROR_ACCESS_DENIED);
    return {};
  }
  ResumeThread(thread.get());
  // Encode UTF-16 script once, with a short ASCII bootstrap on stdin. Write on
  // a separate thread so the output pipe can always be drained at the same time.
  const std::string bootstrap = "& ([scriptblock]::Create([Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('" +
      Utf8(Encoded(script)) + "'))))\r\nexit\r\n";
  std::thread writer([in_write, &bootstrap]() {
    DWORD written = 0;
    WriteFile(in_write, bootstrap.data(), static_cast<DWORD>(bootstrap.size()), &written, nullptr);
  });
  const ULONGLONG started = GetTickCount64();
  std::string output;
  bool failed = false;
  for (;;) {
    DWORD available = 0;
    if (!PeekNamedPipe(out_read, nullptr, 0, nullptr, &available, nullptr)) break;
    if (available) {
      char buffer[4096];
      DWORD received = 0;
      if (!ReadFile(out_read, buffer, std::min<DWORD>(available, static_cast<DWORD>(sizeof(buffer))), &received, nullptr)) break;
      output.append(buffer, received);
      if (output.size() > kOutputLimit) { failed = true; break; }
    } else if (WaitForSingleObject(child.get(), 20) == WAIT_OBJECT_0) {
      // The child may write its reply after the first peek and exit during
      // the wait. Drain that final output before treating process exit as EOF.
      if (!PeekNamedPipe(out_read, nullptr, 0, nullptr, &available, nullptr) ||
          !available) break;
    }
    if (GetTickCount64() - started > timeout_ms) { failed = true; break; }
  }
  // Child is done or timed out; end any blocked input write before joining.
  if (failed || WaitForSingleObject(child.get(), 0) != WAIT_OBJECT_0) {
    TerminateProcess(child.get(), ERROR_TIMEOUT);
  }
  writer.join();
  if (failed) return {};
  const std::string marker = "XIUGOU_FIREWALL_JSON:";
  const auto position = output.rfind(marker);
  if (position == std::string::npos) return {};
  const auto begin = position + marker.size();
  return output.substr(begin, output.find_first_of("\r\n", begin) - begin);
}

std::optional<std::wstring> Target(const Map& args) {
  const auto* input = Field<std::string>(args, "javaPath");
  if (!input) return std::nullopt;
  const auto expected = Normalize(Wide(*input));
  const auto canonical = CanonicalJava(Wide(*input));
  if (expected.empty() || canonical.empty() || expected != Normalize(canonical)) return std::nullopt;
  const int64_t process_id = Integer(args, "processId");
  if (process_id < 0 || process_id > MAXDWORD) return std::nullopt;
  if (process_id && Normalize(ProcessJava(static_cast<DWORD>(process_id))) != expected) return std::nullopt;
  return canonical;
}
std::wstring Variables(const Map& args, const std::wstring& target) {
  return L"$target = " + PsLiteral(target) + L"\n$targetPid = " +
      std::to_wstring(Integer(args, "processId")) + L"\n";
}
Value Inspect(const Map& args) {
  const auto target = Target(args);
  if (!target) return Status("stale", "The current Java executable could not be verified.");
  const auto script = Variables(args, *target) + kCommon + LR"PS(
try {
  $token = Target-Token
  $snapshot = Get-Snapshot
  $rules = @($snapshot.rules | Select-Object * -ExcludeProperty backup)
  Emit @{status=$(if ($rules.Count -eq 0) {'none'} else {'ok'}); javaPath=$target; targetToken=$token; rules=$rules; policyRestricted=$snapshot.policyRestricted}
} catch { Emit @{status=(Error-Status $_); detail=[string]$_.Exception.Message} }
)PS";
  const auto output = RunPowerShell(script, 30000);
  return output.empty() ? Status("unavailable", "Windows firewall inspection could not complete.") : Value(output);
}
Value Repair(const Map& args) {
  const auto target = Target(args);
  const auto* token = Field<std::string>(args, "targetToken");
  const auto* rules = Field<flutter::EncodableList>(args, "rules");
  if (!target || !token || token->empty() || token->size() > 256 || !rules ||
      rules->empty() || rules->size() > 64) return Status("stale");
  std::wstring confirmed = L"$confirmed = @(\n";
  for (const auto& entry : *rules) {
    const auto* rule = std::get_if<Map>(&entry);
    const auto* name = rule ? Field<std::string>(*rule, "name") : nullptr;
    const auto* fingerprint = rule ? Field<std::string>(*rule, "fingerprint") : nullptr;
    if (!name || name->empty() || name->size() > 1024 || !fingerprint || fingerprint->size() != 64 ||
        !std::all_of(fingerprint->begin(), fingerprint->end(), [](char ch) {
          return (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F') || (ch >= '0' && ch <= '9');
        })) return Status("stale");
    confirmed += L"[pscustomobject]@{name=" + PsLiteral(Wide(*name)) +
        L";fingerprint=" + PsLiteral(Wide(*fingerprint)) + L"}\n";
  }
  confirmed += L")\n";
  const auto record_id = Guid();
  if (record_id.empty()) return Status("failed");
  FILETIME creation{}, exit{}, kernel{}, user{};
  if (!GetProcessTimes(GetCurrentProcess(), &creation, &exit, &kernel, &user)) return Status("failed");
  const ULONGLONG owner_time = (static_cast<ULONGLONG>(creation.dwHighDateTime) << 32) | creation.dwLowDateTime;
  const auto elevated = Variables(args, *target) + confirmed + L"$approvedToken=" + PsLiteral(Wide(*token)) +
      L"\n$recordId=" + PsLiteral(record_id) + L"\n$ownerPid=" + std::to_wstring(GetCurrentProcessId()) +
      L"\n$ownerFileTime=" + PsLiteral(std::to_wstring(owner_time)) + L"\n" + kCommon + kRepair;
  // The wrapper starts the fixed Windows PowerShell binary with UAC; it reads
  // the administrator-protected result instead of trusting a writable temp file.
  const auto wrapper = std::wstring(kCommon) + L"\n$record='HKLM:\\SOFTWARE\\XiugouTV\\JavaFirewallRecovery\\' + " +
      PsLiteral(record_id) + L"\n$encoded=" + PsLiteral(Encoded(elevated)) + LR"PS(
try {
  $exe = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
  # Compress the immutable embedded script so UAC's command line stays within
  # Windows' length limit even with long program paths or several rules.
  $bytes = [Convert]::FromBase64String($encoded)
  $memory = [IO.MemoryStream]::new()
  $gzip = [IO.Compression.GZipStream]::new($memory, [IO.Compression.CompressionMode]::Compress, $true)
  $gzip.Write($bytes, 0, $bytes.Length)
  $gzip.Dispose()
  $packed = [Convert]::ToBase64String($memory.ToArray())
  $memory.Dispose()
  $launch = '$b=[Convert]::FromBase64String(''' + $packed + ''');$m=[IO.MemoryStream]::new($b,$false);$g=[IO.Compression.GZipStream]::new($m,[IO.Compression.CompressionMode]::Decompress);$r=[IO.StreamReader]::new($g,[Text.Encoding]::Unicode);& ([scriptblock]::Create($r.ReadToEnd()))'
  $launchEncoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($launch))
  if ($launchEncoded.Length -gt 30000) { throw 'The approved rule set exceeds the safe command length.' }
  $child = Start-Process -FilePath $exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @('-NoLogo','-NoProfile','-NonInteractive','-EncodedCommand',$launchEncoded)
  if (Test-Path -LiteralPath $record) {
    $saved = Get-ItemProperty -LiteralPath $record -Name Result -ErrorAction SilentlyContinue
    if ($saved.Result) { [Console]::WriteLine('XIUGOU_FIREWALL_JSON:' + [string]$saved.Result); return }
    $backup = Get-ItemProperty -LiteralPath $record -Name BackupClixml -ErrorAction SilentlyContinue
    if ($backup.BackupClixml) {
      Emit @{status='failed'; rollbackRecord=$record.Replace('HKLM:', 'HKEY_LOCAL_MACHINE')}
      return
    }
  }
  Emit @{status=$(switch ($child.ExitCode) {10 {'noPrivilege'} 11 {'policy'} 12 {'stale'} 13 {'none'} default {'failed'}})}
} catch {
  $errorCode = $_.Exception.NativeErrorCode
  if (!$errorCode -and $_.Exception.InnerException) { $errorCode = $_.Exception.InnerException.NativeErrorCode }
  Emit @{status=$(if ($errorCode -eq 1223) {'uacCancelled'} elseif ($errorCode -eq 5) {'noPrivilege'} else {'failed'}); detail=[string]$_.Exception.Message}
}
)PS";
  const auto output = RunPowerShell(wrapper, 180000);
  return output.empty() ? Status("failed", "Windows firewall repair did not return a verified result.") : Value(output);
}
}  // namespace

class JavaFirewallChannel::Impl {
 public:
  Impl(flutter::BinaryMessenger* messenger, HWND owner) : state_(std::make_shared<State>()) {
    static std::once_flag registered;
    std::call_once(registered, []() {
      WNDCLASSW wc{};
      wc.lpfnWndProc = WindowProc;
      wc.hInstance = GetModuleHandleW(nullptr);
      wc.lpszClassName = L"XiugouJavaFirewallReplies";
      RegisterClassW(&wc);
    });
    state_->window = CreateWindowExW(0, L"XiugouJavaFirewallReplies", L"", 0,
        0, 0, 0, 0, HWND_MESSAGE, nullptr, GetModuleHandleW(nullptr), this);
    channel_ = std::make_unique<flutter::MethodChannel<Value>>(messenger,
        "xiugou/java_firewall", &flutter::StandardMethodCodec::GetInstance());
    channel_->SetMethodCallHandler([this, owner](const flutter::MethodCall<Value>& call,
        std::unique_ptr<Result> result) {
      const auto* args = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
      if (call.method_name() == "openSettings") {
        const auto opened = reinterpret_cast<INT_PTR>(ShellExecuteW(owner, L"open",
            L"windowsdefender://network", nullptr, nullptr, SW_SHOWNORMAL)) > 32;
        result->Success(Value(Map{{Value("opened"), Value(opened)}}));
        return;
      }
      if (call.method_name() != "inspect" && call.method_name() != "repair" &&
          call.method_name() != "resolveProcessJava") { result->NotImplemented(); return; }
      if (!args) { result->Error("bad_args", "Expected a Java target map."); return; }
      if (!state_->window) { result->Success(Status("unavailable")); return; }
      const auto method = call.method_name();
      auto state = state_;
      std::thread([state, method, arguments = *args, reply = std::move(result)]() mutable {
        Value response;
        try {
          if (method == "resolveProcessJava") {
            const int64_t id = Integer(arguments, "processId");
            const auto path = id > 0 && id <= MAXDWORD ? ProcessJava(static_cast<DWORD>(id)) : L"";
            response = Value(Map{{Value("javaPath"), Value(Utf8(path))}});
          } else { response = method == "inspect" ? Inspect(arguments) : Repair(arguments); }
        } catch (...) { response = Status("failed", "Windows firewall request could not complete."); }
        std::lock_guard<std::mutex> lock(state->mutex);
        if (!state->window) return;
        state->replies.emplace_back(std::move(reply), std::move(response));
        PostMessageW(state->window, kReply, 0, 0);
      }).detach();
    });
  }
  ~Impl() {
    channel_->SetMethodCallHandler(nullptr);
    HWND window;
    {
      std::lock_guard<std::mutex> lock(state_->mutex);
      window = state_->window;
      state_->window = nullptr;
      state_->replies.clear();
    }
    if (window) DestroyWindow(window);
  }
 private:
  struct State {
    std::mutex mutex;
    HWND window = nullptr;
    std::deque<std::pair<std::unique_ptr<Result>, Value>> replies;
  };
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* self = reinterpret_cast<Impl*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      self = static_cast<Impl*>(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    if (message == kReply && self) {
      std::deque<std::pair<std::unique_ptr<Result>, Value>> replies;
      {
        std::lock_guard<std::mutex> lock(self->state_->mutex);
        replies.swap(self->state_->replies);
      }
      for (auto& entry : replies) entry.first->Success(entry.second);
      return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }
  std::shared_ptr<State> state_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
};

JavaFirewallChannel::JavaFirewallChannel(flutter::BinaryMessenger* messenger, HWND owner)
    : impl_(std::make_unique<Impl>(messenger, owner)) {}
JavaFirewallChannel::~JavaFirewallChannel() = default;
std::unique_ptr<JavaFirewallChannel> RegisterJavaFirewallChannel(
    flutter::BinaryMessenger* messenger, HWND owner) {
  return std::make_unique<JavaFirewallChannel>(messenger, owner);
}
