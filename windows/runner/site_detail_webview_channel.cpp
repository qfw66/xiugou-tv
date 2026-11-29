#include <winsock2.h>
#include <ws2tcpip.h>

#include "site_detail_webview_channel.h"

#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <wrl.h>

#include <algorithm>
#include <cstdint>
#include <cwchar>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "site_detail_webview_probe.h"

#pragma comment(lib, "ws2_32.lib")

namespace {
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using flutter::EncodableMap;
using Value = flutter::EncodableValue;
using Reply = std::unique_ptr<flutter::MethodResult<Value>>;
using View = std::wstring_view;

constexpr char kLoading[] = R"({"state":"loading"})";
constexpr char kChallenge[] = R"({"state":"challenge"})";
constexpr char kUnavailable[] = R"({"state":"unavailable"})";
constexpr size_t kMaxUrl = 8192;
constexpr size_t kMaxJson = 2 * 1024 * 1024;  // UTF-16 code units.
constexpr UINT kReleaseWindow = WM_APP + 1;

void Json(Reply reply, std::string value) {
  if (reply) reply->Success(Value(std::move(value)));
}
void Cancelled(Reply reply) {
  if (reply) reply->Error("cancelled", "The verification session was closed.");
}

struct TaskString {
  LPWSTR data = nullptr;
  ~TaskString() { CoTaskMemFree(data); }
};

const Value* Field(const EncodableMap& args, const char* name) {
  const auto it = args.find(Value(name));
  return it == args.end() ? nullptr : &it->second;
}

std::optional<int64_t> SessionId(const EncodableMap& args) {
  const auto* v = Field(args, "id");
  if (v) {
    if (auto i = std::get_if<int32_t>(v)) return *i;
    if (auto i = std::get_if<int64_t>(v)) return *i;
  }
  return std::nullopt;
}

std::optional<std::wstring> Text(const EncodableMap& args, const char* key,
                                 size_t max_bytes) {
  const auto* v = Field(args, key);
  const auto* s = v ? std::get_if<std::string>(v) : nullptr;
  if (!s || s->size() > max_bytes || s->find('\0') != std::string::npos) {
    return std::nullopt;
  }
  if (s->empty()) return std::wstring();
  const int len = static_cast<int>(s->size());
  std::wstring out(s->size(), L'\0');
  const int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s->data(),
                                    len, out.data(), len);
  if (!n) return std::nullopt;
  out.resize(n);
  return out;
}

std::optional<std::string> ProbeJson(LPCWSTR text) {
  const size_t n = wcsnlen_s(text, kMaxJson + 1);
  if (n < 2 || n > kMaxJson || text[0] != L'{' || text[n - 1] != L'}') {
    return std::nullopt;
  }
  const int len = static_cast<int>(n);
  const int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text,
                                        len, nullptr, 0, nullptr, nullptr);
  if (!bytes) return std::nullopt;
  std::string out(bytes, '\0');
  if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, len,
                          out.data(), bytes, nullptr, nullptr) != bytes) {
    return std::nullopt;
  }
  return out;
}

bool Digit(wchar_t c) { return c >= L'0' && c <= L'9'; }
bool Alpha(wchar_t c) {
  return (c >= L'A' && c <= L'Z') || (c >= L'a' && c <= L'z');
}
bool Alnum(wchar_t c) { return Alpha(c) || Digit(c); }
bool Unreserved(wchar_t c) {
  return Alnum(c) || c == L'-' || c == L'.' || c == L'_' || c == L'~';
}
std::wstring Lower(View text) {
  std::wstring out(text);
  for (auto& c : out) {
    if (c >= L'A' && c <= L'Z') c = static_cast<wchar_t>(c + (L'a' - L'A'));
  }
  return out;
}
bool Starts(View s, View prefix) { return s.substr(0, prefix.size()) == prefix; }

std::optional<unsigned> Port(View s) {
  if (s.empty() || s.size() > 5) return std::nullopt;
  unsigned port = 0;
  for (auto c : s) {
    if (!Digit(c)) return std::nullopt;
    port = port * 10 + static_cast<unsigned>(c - L'0');
  }
  if (port == 0 || port > 65535) return std::nullopt;
  return port;
}

bool DnsName(View s) {
  if (s.empty() || s.size() > 253) return false;
  for (;;) {
    const auto dot = s.find(L'.');
    const auto label = s.substr(0, dot);
    if (label.empty() || label.size() > 63 || !Alnum(label.front()) ||
        !Alnum(label.back()) || !std::all_of(label.begin(), label.end(),
            [](wchar_t c) { return Alnum(c) || c == L'-'; })) return false;
    if (dot == View::npos) return true;
    s.remove_prefix(dot + 1);
  }
}

bool PublicDnsName(View host) {
  if (!DnsName(host)) return false;
  const auto dot = host.rfind(L'.');
  if (dot == View::npos) return false;
  const auto tld = host.substr(dot + 1);
  if (tld.size() < 2 || (!std::all_of(tld.begin(), tld.end(), Alpha) &&
                         !Starts(tld, L"xn--"))) return false;
  for (View local : {L"local", L"localhost", L"localdomain", L"internal",
                     L"lan", L"home", L"corp", L"onion", L"arpa"}) {
    if (tld == local) return false;
  }
  return true;
}

// Only an endpoint validated and reconstructed here can reach the browser's
// command line. Proxy hosts, unlike navigation targets, may be loopback IPs.
std::optional<std::wstring> ProxyArguments(View input) {
  if (input.empty()) return std::wstring();
  if (input == L"DIRECT") return L"--no-proxy-server";
  if (Starts(input, L"http://")) input.remove_prefix(7);
  const auto colon = input.rfind(L':');
  if (colon == View::npos) return std::nullopt;
  const auto port = Port(input.substr(colon + 1));
  auto name = input.substr(0, colon);
  if (!port || name.empty()) return std::nullopt;
  std::wstring host;
  if (name.front() == L'[' && name.back() == L']' && name.size() > 2) {
    IN6_ADDR addr{};
    wchar_t canonical[INET6_ADDRSTRLEN]{};
    if (InetPtonW(AF_INET6, std::wstring(name.substr(1, name.size() - 2)).c_str(),
                  &addr) != 1 ||
        !InetNtopW(AF_INET6, &addr, canonical, INET6_ADDRSTRLEN)) return std::nullopt;
    host = std::wstring(L"[") + canonical + L"]";
  } else {
    if (name.back() == L'.') name.remove_suffix(1);
    if (!DnsName(name)) return std::nullopt;
    host = Lower(name);
  }
  return L"--proxy-server=http://" + host + L":" + std::to_wstring(*port);
}

bool ProfilePath(std::wstring* path) {
  std::replace(path->begin(), path->end(), L'/', L'\\');
  View s(*path);
  if (s.size() < 4 || s.size() >= 32767 || !Alpha(s[0]) ||
      s[1] != L':' || s[2] != L'\\') return false;
  s.remove_prefix(3);  // No UNC/device paths, drive-relative paths, ADS or traversal.
  if (s.back() == L'\\') s.remove_suffix(1);
  for (;;) {
    const auto slash = s.find(L'\\');
    const auto part = s.substr(0, slash);
    if (part.empty() || part.back() == L'.' || part.back() == L' ' ||
        std::any_of(part.begin(), part.end(), [](wchar_t c) {
          return c < 32 || View(L"<>:\"|?*").find(c) != View::npos;
        })) return false;
    if (slash == View::npos) return true;
    s.remove_prefix(slash + 1);
  }
}

struct Url {
  bool https;
  std::wstring host;
  unsigned port;
  std::wstring path;
  std::wstring extra;
  bool SameOrigin(const Url& b) const {
    return https == b.https && host == b.host && port == b.port;
  }
};

// Parse a deliberately small ASCII HTTP(S) grammar, before a browser can
// normalize credentials, IP aliases, backslashes or escaped path separators.
std::optional<Url> ParseUrl(View s) {
  if (s.size() > kMaxUrl || !std::all_of(s.begin(), s.end(), [](wchar_t c) {
        return c > 32 && c < 127 && c != L'\\';
      })) return std::nullopt;
  const auto scheme = s.find(L"://");
  if (scheme == View::npos) return std::nullopt;
  const auto protocol = Lower(s.substr(0, scheme));
  if (protocol != L"https" && protocol != L"http") return std::nullopt;
  s.remove_prefix(scheme + 3);
  const auto slash = s.find(L'/');
  if (slash == View::npos) return std::nullopt;
  const auto authority = s.substr(0, slash);
  const auto colon = authority.find(L':');
  auto host = Lower(authority.substr(0, colon));
  if (!PublicDnsName(host)) return std::nullopt;
  unsigned port = protocol == L"https" ? 443 : 80;
  if (colon != View::npos) {
    const auto n = Port(authority.substr(colon + 1));
    if (!n) return std::nullopt;
    port = *n;
  }
  s.remove_prefix(slash);
  const auto extra = s.find_first_of(L"?#");
  return Url{protocol == L"https", std::move(host), port,
             std::wstring(s.substr(0, extra)),
             extra == View::npos ? std::wstring() : std::wstring(s.substr(extra))};
}

bool DetailPath(View path) {
  const std::wstring lower = Lower(path);
  View p(lower);
  if (Starts(p, L"/index.php/")) p.remove_prefix(10);
  for (View prefix : {L"/voddetail/", L"/detail/id/", L"/vod/detail/id/",
                      L"/detail/", L"/vod/detail/"}) {
    if (!Starts(p, prefix)) continue;
    p.remove_prefix(prefix.size());
    const auto dot = p.find(L'.');
    if (dot == View::npos || dot == 0 || dot > 128 || !Alnum(p.front())) return false;
    const auto ext = p.substr(dot);
    return (ext == L".htm" || ext == L".html" || ext == L".shtm" || ext == L".shtml") &&
           std::all_of(p.begin(), p.begin() + dot,
                       [](wchar_t c) { return Alnum(c) || c == L'-' || c == L'_'; });
  }
  return false;
}

bool TokenChar(wchar_t c) { return Unreserved(c) || c == L'+' || c == L'/' || c == L'='; }
int Hex(wchar_t c) {
  if (Digit(c)) return c - L'0';
  if (c >= L'a' && c <= L'f') return c - L'a' + 10;
  if (c >= L'A' && c <= L'F') return c - L'A' + 10;
  return -1;
}
bool Token(View s) {
  for (size_t i = 0; i < s.size(); ++i) {
    if (TokenChar(s[i])) continue;
    if (s[i] != L'%' || i + 2 >= s.size()) return false;
    const int hi = Hex(s[i + 1]), lo = Hex(s[i + 2]);
    if (hi < 0 || lo < 0 || !TokenChar(static_cast<wchar_t>(hi * 16 + lo))) return false;
    i += 2;
  }
  return true;
}

bool ChallengeParams(View s, bool detail) {
  while (!s.empty()) {
    const auto amp = s.find(L'&');
    const auto field = s.substr(0, amp);
    const auto eq = field.find(L'=');
    const auto name = field.substr(0, eq);
    if (name.empty() || !std::all_of(name.begin(), name.end(), Unreserved) ||
        (detail && (!Starts(name, L"__cf_chl_") || name.size() == 9 ||
                    eq == View::npos || eq + 1 == field.size())) ||
        (eq != View::npos && !Token(field.substr(eq + 1)))) return false;
    if (amp == View::npos) break;
    s.remove_prefix(amp + 1);
    if (s.empty()) return false;
  }
  return true;
}

bool ChallengeExtra(View extra, bool detail) {
  const auto hash = extra.find(L'#');
  const auto query = extra.substr(0, hash);
  if (!query.empty() && (query.front() != L'?' ||
                         !ChallengeParams(query.substr(1), detail))) return false;
  if (hash == View::npos) return true;
  const auto frag = extra.substr(hash + 1);
  if (frag.empty()) return true;
  if (Starts(frag, L"__cf_chl_")) return ChallengeParams(frag, true);
  return (!detail || Starts(frag, L"cf-") || Starts(frag, L"challenge-")) &&
         std::all_of(frag.begin(), frag.end(), Unreserved);
}

bool CdnChallenge(View path) {
  if (!Starts(path, L"/cdn-cgi/challenge-platform/") &&
      !Starts(path, L"/cdn-cgi/challenge/") && path != L"/cdn-cgi/l/chk_jschl" &&
      path != L"/cdn-cgi/l/chk_captcha") return false;
  path.remove_prefix(1);
  while (!path.empty()) {
    const auto slash = path.find(L'/');
    const auto segment = path.substr(0, slash);
    if (segment.empty() || segment == L"." || segment == L".." ||
        !std::all_of(segment.begin(), segment.end(), Unreserved)) return false;
    if (slash == View::npos) break;
    path.remove_prefix(slash + 1);
  }
  return true;
}

enum class Page { blocked, detail, challenge };
enum class Status { active, cancelled, unavailable };

class Session : public std::enable_shared_from_this<Session> {
 public:
  Session(int64_t session_id, HWND owner, Url route, std::wstring url)
      : id(session_id), owner_(owner), route_(std::move(route)), url_(std::move(url)) {}
  const int64_t id;
  void Start(Reply reply, const std::wstring& profile, const std::wstring& proxy);
  void Poll(Reply reply);
  void Present(Reply reply);
  void Dispose() {
    Finish(Status::cancelled);
    ReleaseWindow();
  }

 private:
  bool active() const { return status_ == Status::active; }
  Page Classify(View source) const {
    const auto u = ParseUrl(source);
    if (!u || !route_.SameOrigin(*u)) return Page::blocked;
    if (u->path == route_.path && ChallengeExtra(u->extra, true)) return Page::detail;
    if (CdnChallenge(u->path) && ChallengeExtra(u->extra, false)) return Page::challenge;
    return Page::blocked;
  }
  bool AllowedFrame(View uri) const {
    if (uri == L"about:blank" || uri == L"about:srcdoc") return true;
    if (Classify(uri) != Page::blocked) return true;
    const auto u = ParseUrl(uri);
    return u && u->https && u->port == 443 && u->host == L"challenges.cloudflare.com" &&
           CdnChallenge(u->path) && ChallengeExtra(u->extra, false);
  }
  bool AllowedResource(ICoreWebView2WebResourceRequestedEventArgs* args) const {
    COREWEBVIEW2_WEB_RESOURCE_CONTEXT kind{};
    ComPtr<ICoreWebView2WebResourceRequest> request;
    TaskString raw;
    if (!active() || FAILED(args->get_ResourceContext(&kind)) ||
        kind == COREWEBVIEW2_WEB_RESOURCE_CONTEXT_MEDIA ||
        FAILED(args->get_Request(&request)) || !request ||
        FAILED(request->get_Uri(&raw.data)) || !raw.data) return false;
    const auto length = wcsnlen_s(raw.data, kMaxUrl + 1);
    if (length > kMaxUrl) return false;
    const View uri(raw.data, length);
    const auto u = ParseUrl(uri.substr(0, uri.find_first_of(L"?#")));
    return u && (route_.SameOrigin(*u) ||
        (u->https && u->port == 443 && u->host == L"challenges.cloudflare.com"));
  }
  std::wstring Source() const {
    TaskString s;
    if (!web_ || FAILED(web_->get_Source(&s.data)) || !s.data) return {};
    const auto len = wcsnlen_s(s.data, kMaxUrl + 1);
    return len <= kMaxUrl ? std::wstring(s.data, len) : std::wstring();
  }
  const char* WaitingState() const {
    return cdn_document_ || target_ == Page::challenge ? kChallenge : kLoading;
  }
  void InvalidateProbe() {
    ++epoch_;
    Json(std::move(poll_), WaitingState());
  }
  void Finish(Status status, const char* open_error = "failed");
  void EnvironmentError(HRESULT hr);
  bool CreateHost();
  void ReleaseWindow();
  void Resize() const;
  bool Configure();
  HRESULT Starting(ICoreWebView2NavigationStartingEventArgs* args, bool frame);
  void Completed(ICoreWebView2NavigationCompletedEventArgs* args);
  void Changed(ICoreWebView2SourceChangedEventArgs* args);
  static LRESULT CALLBACK WindowProc(HWND window, UINT msg, WPARAM wp, LPARAM lp);

  HWND owner_;
  HWND window_ = nullptr;
  HWND previous_focus_ = nullptr;
  Url route_;
  std::wstring url_;
  Status status_ = Status::active;
  bool presented_ = false;
  bool has_navigation_ = false;
  bool ready_ = false;
  bool challenge_http_error_ = false;
  // A same-document history change must not turn a /cdn-cgi/ document into
  // a readable detail document. Only a fresh top-level navigation can do so.
  bool cdn_document_ = false;
  Page target_ = Page::detail;
  UINT64 navigation_ = 0;
  uint64_t epoch_ = 0;
  ComPtr<ICoreWebView2Environment> environment_;
  ComPtr<ICoreWebView2Controller> controller_;
  ComPtr<ICoreWebView2> web_;
  Reply begin_;
  Reply poll_;
};

void Session::Finish(Status status, const char* open_error) {
  if (!active()) return;
  status_ = status;
  ++epoch_;
  // Accelerator and navigation callbacks must return before controller teardown.
  if (window_) PostMessageW(window_, kReleaseWindow, 0, 0);
  auto begin = std::move(begin_);
  auto poll = std::move(poll_);
  if (status == Status::cancelled) {
    Cancelled(std::move(begin));
    Cancelled(std::move(poll));
  } else {
    if (begin) begin->Error(open_error, "Unable to open the verification browser.");
    Json(std::move(poll), kUnavailable);
  }
}

void Session::EnvironmentError(HRESULT hr) {
  TaskString version;
  const auto missing = HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
  const bool no_runtime = hr == missing &&
      GetAvailableCoreWebView2BrowserVersionString(nullptr, &version.data) == missing;
  Finish(Status::unavailable, no_runtime ? "runtime_missing" : "failed");
}

void Session::Start(Reply reply, const std::wstring& profile, const std::wstring& proxy) {
  begin_ = std::move(reply);
  auto options = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
  if (!CreateHost() || !options ||
      (!proxy.empty() && FAILED(options->put_AdditionalBrowserArguments(proxy.c_str()))) ||
      FAILED(options->put_AllowSingleSignOnUsingOSPrimaryAccount(FALSE))) {
    Finish(Status::unavailable);
    return;
  }
  const auto weak = weak_from_this();
  const HRESULT create = CreateCoreWebView2EnvironmentWithOptions(nullptr, profile.c_str(),
      options.Get(), Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
      [weak](HRESULT hr, ICoreWebView2Environment* env) -> HRESULT {
        auto s = weak.lock();
        if (!s || !s->active()) return S_OK;
        if (FAILED(hr) || !env) { s->EnvironmentError(hr); return S_OK; }
        s->environment_ = env;
        const HRESULT create_controller = env->CreateCoreWebView2Controller(s->window_,
            Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [weak](HRESULT created, ICoreWebView2Controller* controller) -> HRESULT {
              auto session = weak.lock();
              if (!session || !session->active()) {
                if (controller) controller->Close();
                return S_OK;
              }
              if (SUCCEEDED(created) && controller) {
                session->controller_ = controller;
                if (SUCCEEDED(controller->put_IsVisible(FALSE)) &&
                    SUCCEEDED(controller->get_CoreWebView2(&session->web_)) && session->web_ &&
                    session->Configure()) {
                  session->Resize();
                  if (SUCCEEDED(session->web_->Navigate(session->url_.c_str()))) {
                    if (auto begin = std::move(session->begin_)) begin->Success();
                    return S_OK;
                  }
                }
              }
              session->Finish(Status::unavailable);
              return S_OK;
            }).Get());
        if (FAILED(create_controller)) s->Finish(Status::unavailable);
        return S_OK;
      }).Get());
  if (FAILED(create)) EnvironmentError(create);
}

bool Session::CreateHost() {
  if (!IsWindow(owner_)) return false;
  static constexpr wchar_t kClass[] = L"XiugouTV.SiteDetailVerification";
  static const ATOM registered = [] {
    WNDCLASSW wc{};
    wc.lpfnWndProc = WindowProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kClass;
    return RegisterClassW(&wc);
  }();
  if (!registered) return false;
  RECT owner{};
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!GetWindowRect(owner_, &owner) ||
      !GetMonitorInfoW(MonitorFromWindow(owner_, MONITOR_DEFAULTTONEAREST), &monitor)) return false;
  const RECT& work = monitor.rcWork;
  const LONG w = std::min<LONG>(900, work.right - work.left);
  const LONG h = std::min<LONG>(660, work.bottom - work.top);
  const LONG x = std::clamp(owner.left + (owner.right - owner.left - w) / 2, work.left, work.right - w);
  const LONG y = std::clamp(owner.top + (owner.bottom - owner.top - h) / 2, work.top, work.bottom - h);
  return CreateWindowExW(WS_EX_DLGMODALFRAME, kClass, L"\u7AD9\u70B9\u9A8C\u8BC1",
      WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME | WS_CLIPCHILDREN,
      x, y, w, h, owner_, nullptr, GetModuleHandleW(nullptr), this) != nullptr;
}

void Session::Resize() const {
  RECT bounds{};
  if (controller_ && GetClientRect(window_, &bounds)) controller_->put_Bounds(bounds);
}

void Session::Present(Reply reply) {
  if (status_ == Status::cancelled) { Cancelled(std::move(reply)); return; }
  if (!active() || begin_ || !window_ || !controller_ || FAILED(controller_->put_IsVisible(TRUE))) {
    reply->Error("failed", "The verification browser is not available.");
    return;
  }
  if (!presented_) previous_focus_ = GetFocus();
  presented_ = true;
  ShowWindow(window_, SW_SHOW);
  SetForegroundWindow(window_);
  SetFocus(window_);
  controller_->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
  reply->Success();
}

void Session::ReleaseWindow() {
  const HWND window = std::exchange(window_, nullptr);
  const bool restore = presented_ && window && GetForegroundWindow() == window;
  presented_ = false;
  if (window) SetWindowLongPtrW(window, GWLP_USERDATA, 0);
  auto controller = std::move(controller_);
  if (controller) controller->Close();
  web_.Reset();
  environment_.Reset();
  if (window) DestroyWindow(window);
  if (restore && IsWindow(owner_) && IsWindowEnabled(owner_)) {
    SetForegroundWindow(owner_);
    SetFocus(IsChild(owner_, previous_focus_) ? previous_focus_ : owner_);
  }
}

LRESULT CALLBACK Session::WindowProc(HWND window, UINT msg, WPARAM wp, LPARAM lp) {
  auto* raw = reinterpret_cast<Session*>(GetWindowLongPtrW(window, GWLP_USERDATA));
  if (msg == WM_NCCREATE) {
    raw = static_cast<Session*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
    SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(raw));
    raw->window_ = window;
  }
  if (const auto s = raw ? raw->weak_from_this().lock() : nullptr) {
    switch (msg) {
      case WM_SIZE: s->Resize(); return 0;
      case WM_MOVE:
        if (s->controller_) s->controller_->NotifyParentWindowPositionChanged();
        break;
      case WM_SETFOCUS:
        if (s->presented_ && s->controller_) s->controller_->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
        return 0;
      case WM_KEYDOWN:
        if (wp != VK_ESCAPE) break;
        [[fallthrough]];
      case WM_CLOSE: s->Dispose(); return 0;
      case kReleaseWindow: if (!s->active()) s->ReleaseWindow(); return 0;
      case WM_NCDESTROY:
        SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        s->window_ = nullptr;
        s->Dispose();
        break;
    }
  }
  return DefWindowProcW(window, msg, wp, lp);
}

HRESULT Session::Starting(ICoreWebView2NavigationStartingEventArgs* args, bool frame) {
  TaskString uri;
  const bool known = SUCCEEDED(args->get_Uri(&uri.data)) && uri.data &&
                     wcsnlen_s(uri.data, kMaxUrl + 1) <= kMaxUrl;
  if (!active()) return args->put_Cancel(TRUE);
  if (frame) return known && AllowedFrame(uri.data) ? S_OK : args->put_Cancel(TRUE);
  BOOL redirect = FALSE;
  UINT64 nav = 0;
  const bool identified = SUCCEEDED(args->get_NavigationId(&nav)) &&
                          SUCCEEDED(args->get_IsRedirected(&redirect));
  if (identified && redirect && has_navigation_ && nav != navigation_) {
    return args->put_Cancel(TRUE);  // A redirect from a superseded navigation.
  }
  const Page page = known ? Classify(uri.data) : Page::blocked;
  if (!identified || page == Page::blocked) {
    const HRESULT hr = args->put_Cancel(TRUE);
    Finish(Status::unavailable);
    return hr;
  }
  has_navigation_ = true;
  navigation_ = nav;
  ready_ = false;
  challenge_http_error_ = false;
  target_ = page;
  cdn_document_ = page == Page::challenge;
  InvalidateProbe();
  return S_OK;
}

void Session::Changed(ICoreWebView2SourceChangedEventArgs* args) {
  if (!active() || !has_navigation_) return;
  const Page page = Classify(Source());
  BOOL new_document = FALSE;
  if (page == Page::blocked || FAILED(args->get_IsNewDocument(&new_document))) {
    Finish(Status::unavailable);
    return;
  }
  if (new_document) {
    ready_ = false;
    cdn_document_ = cdn_document_ || page == Page::challenge;
  }
  target_ = page;
  InvalidateProbe();  // Includes pushState/fragment changes with no NavigationStarting.
}

void Session::Completed(ICoreWebView2NavigationCompletedEventArgs* args) {
  if (!active() || !has_navigation_) return;
  UINT64 nav = 0;
  if (FAILED(args->get_NavigationId(&nav))) { Finish(Status::unavailable); return; }
  if (nav != navigation_) return;
  BOOL ok = FALSE;
  int status = 0;
  ComPtr<ICoreWebView2NavigationCompletedEventArgs2> http;
  if (FAILED(args->get_IsSuccess(&ok)) || FAILED(args->QueryInterface(IID_PPV_ARGS(&http))) ||
      FAILED(http->get_HttpStatusCode(&status))) { Finish(Status::unavailable); return; }
  // A committed 403/429/503 can carry the actual challenge. A TLS, network,
  // cancellation, no-content or ordinary error response is never evidence.
  challenge_http_error_ = status == 403 || status == 429 || status == 503;
  if (!ok) {
    COREWEBVIEW2_WEB_ERROR_STATUS error{};
    if (!challenge_http_error_ || FAILED(args->get_WebErrorStatus(&error)) ||
        (error != COREWEBVIEW2_WEB_ERROR_STATUS_UNKNOWN &&
         error != COREWEBVIEW2_WEB_ERROR_STATUS_ERROR_HTTP_INVALID_SERVER_RESPONSE)) {
      Finish(Status::unavailable);
      return;
    }
  }
  if (status == 204 || status == 205 || (status >= 400 && !challenge_http_error_)) {
    Finish(Status::unavailable);
    return;
  }
  target_ = Classify(Source());
  if (target_ == Page::blocked) { Finish(Status::unavailable); return; }
  ready_ = true;
}

bool Session::Configure() {
  ComPtr<ICoreWebView2Settings> settings;
  ComPtr<ICoreWebView2Settings3> keys;
  ComPtr<ICoreWebView2Settings4> forms;
  ComPtr<ICoreWebView2_4> downloads;
  ComPtr<ICoreWebView2_5> certificates;
  ComPtr<ICoreWebView2_10> auth;
  ComPtr<ICoreWebView2_14> tls;
  ComPtr<ICoreWebView2_18> external;
  ComPtr<ICoreWebView2_22> filters;
  ComPtr<ICoreWebView2WebResourceResponse> blocked;
  if (FAILED(web_.As(&filters)) ||
      FAILED(environment_->CreateWebResourceResponse(nullptr, 403, L"Forbidden",
          L"Cache-Control: no-store", &blocked)) || !blocked ||
      FAILED(filters->AddWebResourceRequestedFilterWithRequestSourceKinds(L"*",
          COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL, COREWEBVIEW2_WEB_RESOURCE_REQUEST_SOURCE_KINDS_ALL))) return false;
  if (FAILED(web_->get_Settings(&settings)) || !settings || FAILED(settings.As(&keys)) ||
      FAILED(settings.As(&forms)) || FAILED(web_.As(&downloads)) || FAILED(web_.As(&certificates)) ||
      FAILED(web_.As(&auth)) || FAILED(web_.As(&tls)) || FAILED(web_.As(&external)) ||
      FAILED(settings->put_AreDefaultContextMenusEnabled(FALSE)) || FAILED(settings->put_AreDevToolsEnabled(FALSE)) ||
      FAILED(settings->put_AreDefaultScriptDialogsEnabled(FALSE)) || FAILED(settings->put_IsBuiltInErrorPageEnabled(FALSE)) ||
      FAILED(settings->put_AreHostObjectsAllowed(FALSE)) || FAILED(settings->put_IsWebMessageEnabled(FALSE)) ||
      FAILED(keys->put_AreBrowserAcceleratorKeysEnabled(FALSE)) || FAILED(forms->put_IsPasswordAutosaveEnabled(FALSE)) ||
      FAILED(forms->put_IsGeneralAutofillEnabled(FALSE))) return false;

  // Every policy is installed before Navigate. Registrations live exactly as
  // long as the controller; no callback owns the session or the messenger.
  const auto weak = weak_from_this();
  EventRegistrationToken token{};
  return SUCCEEDED(web_->add_WebResourceRequested(Callback<ICoreWebView2WebResourceRequestedEventHandler>(
      [weak, blocked](auto*, auto* a) -> HRESULT {
        auto s = weak.lock();
        return s && s->AllowedResource(a) ? S_OK : a->put_Response(blocked.Get());
      }).Get(), &token)) &&
    SUCCEEDED(web_->add_NewWindowRequested(Callback<ICoreWebView2NewWindowRequestedEventHandler>(
      [](auto*, auto* a) -> HRESULT { return a->put_Handled(TRUE); }).Get(), &token)) &&
    SUCCEEDED(external->add_LaunchingExternalUriScheme(Callback<ICoreWebView2LaunchingExternalUriSchemeEventHandler>(
      [](auto*, auto* a) -> HRESULT { return a->put_Cancel(TRUE); }).Get(), &token)) &&
    SUCCEEDED(downloads->add_DownloadStarting(Callback<ICoreWebView2DownloadStartingEventHandler>(
      [](auto*, auto* a) -> HRESULT { a->put_Handled(TRUE); return a->put_Cancel(TRUE); }).Get(), &token)) &&
    SUCCEEDED(web_->add_PermissionRequested(Callback<ICoreWebView2PermissionRequestedEventHandler>(
      [](auto*, auto* a) -> HRESULT { return a->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY); }).Get(), &token)) &&
    SUCCEEDED(auth->add_BasicAuthenticationRequested(Callback<ICoreWebView2BasicAuthenticationRequestedEventHandler>(
      [](auto*, auto* a) -> HRESULT { return a->put_Cancel(TRUE); }).Get(), &token)) &&
    SUCCEEDED(certificates->add_ClientCertificateRequested(Callback<ICoreWebView2ClientCertificateRequestedEventHandler>(
      [](auto*, auto* a) -> HRESULT { a->put_Handled(TRUE); return a->put_Cancel(TRUE); }).Get(), &token)) &&
    SUCCEEDED(tls->add_ServerCertificateErrorDetected(Callback<ICoreWebView2ServerCertificateErrorDetectedEventHandler>(
      [](auto*, auto* a) -> HRESULT { return a->put_Action(COREWEBVIEW2_SERVER_CERTIFICATE_ERROR_ACTION_CANCEL); }).Get(), &token)) &&
    SUCCEEDED(web_->add_NavigationStarting(Callback<ICoreWebView2NavigationStartingEventHandler>(
      [weak](auto*, auto* a) -> HRESULT {
        auto s = weak.lock(); return s ? s->Starting(a, false) : a->put_Cancel(TRUE);
      }).Get(), &token)) &&
    SUCCEEDED(web_->add_FrameNavigationStarting(Callback<ICoreWebView2NavigationStartingEventHandler>(
      [weak](auto*, auto* a) -> HRESULT {
        auto s = weak.lock(); return s ? s->Starting(a, true) : a->put_Cancel(TRUE);
      }).Get(), &token)) &&
    SUCCEEDED(web_->add_SourceChanged(Callback<ICoreWebView2SourceChangedEventHandler>(
      [weak](auto*, auto* a) -> HRESULT { if (auto s = weak.lock()) s->Changed(a); return S_OK; }).Get(), &token)) &&
    SUCCEEDED(web_->add_NavigationCompleted(Callback<ICoreWebView2NavigationCompletedEventHandler>(
      [weak](auto*, auto* a) -> HRESULT { if (auto s = weak.lock()) s->Completed(a); return S_OK; }).Get(), &token)) &&
    SUCCEEDED(web_->add_ProcessFailed(Callback<ICoreWebView2ProcessFailedEventHandler>(
      [weak](auto*, auto*) -> HRESULT { if (auto s = weak.lock()) s->Finish(Status::unavailable); return S_OK; }).Get(), &token)) &&
    SUCCEEDED(controller_->add_AcceleratorKeyPressed(Callback<ICoreWebView2AcceleratorKeyPressedEventHandler>(
      [weak](auto*, auto* a) -> HRESULT {
        UINT key = 0;
        COREWEBVIEW2_KEY_EVENT_KIND kind{};
        if (SUCCEEDED(a->get_VirtualKey(&key)) && key == VK_ESCAPE && SUCCEEDED(a->get_KeyEventKind(&kind)) &&
            (kind == COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN || kind == COREWEBVIEW2_KEY_EVENT_KIND_SYSTEM_KEY_DOWN)) {
          a->put_Handled(TRUE);
          if (auto s = weak.lock()) s->Finish(Status::cancelled);
        }
        return S_OK;
      }).Get(), &token));
}

void Session::Poll(Reply reply) {
  if (status_ == Status::cancelled) { Cancelled(std::move(reply)); return; }
  if (!active()) { Json(std::move(reply), kUnavailable); return; }
  if (!ready_ || cdn_document_ || poll_) { Json(std::move(reply), WaitingState()); return; }
  const auto before = epoch_;
  auto source = Source();
  if (status_ == Status::cancelled) { Cancelled(std::move(reply)); return; }
  if (!active()) { Json(std::move(reply), kUnavailable); return; }
  if (before != epoch_) { Json(std::move(reply), WaitingState()); return; }
  const Page page = Classify(source);
  if (page == Page::blocked) { Finish(Status::unavailable); Json(std::move(reply), kUnavailable); return; }
  if (page == Page::challenge) { Json(std::move(reply), kChallenge); return; }
  const auto epoch = ++epoch_;
  poll_ = std::move(reply);
  const HRESULT hr = web_->ExecuteScript(kSiteDetailWebProbe,
      Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
      [weak = weak_from_this(), epoch, source = std::move(source)](HRESULT script, LPCWSTR raw) -> HRESULT {
        auto s = weak.lock();
        if (!s || !s->active() || !s->poll_ || s->epoch_ != epoch) return S_OK;
        const auto current = s->Source();
        if (!s->active() || !s->poll_ || s->epoch_ != epoch) return S_OK;
        auto result = std::move(s->poll_);
        const auto current_page = s->Classify(current);
        if (current_page == Page::blocked) {
          s->Finish(Status::unavailable);
          Json(std::move(result), kUnavailable);
        } else if (s->cdn_document_ || current_page == Page::challenge) {
          Json(std::move(result), kChallenge);
        } else if (!s->ready_ || current != source) {
          Json(std::move(result), kLoading);
        } else {
          auto json = SUCCEEDED(script) ? ProbeJson(raw) : std::nullopt;
          if (!json || (s->challenge_http_error_ && *json != kChallenge && *json != kLoading)) {
            Json(std::move(result), kUnavailable);
          } else {
            Json(std::move(result), std::move(*json));
          }
        }
        return S_OK;
      }).Get());
  if (FAILED(hr) && epoch == epoch_) Json(std::move(poll_), kUnavailable);
}

}  // namespace

struct SiteDetailWebViewChannel::Impl {
  Impl(flutter::BinaryMessenger* messenger, HWND owner_window)
      : owner(owner_window), channel(messenger, "xiugou_tv/site_detail_webview",
                                     &flutter::StandardMethodCodec::GetInstance()) {
    channel.SetMethodCallHandler([this](const flutter::MethodCall<Value>& call, Reply reply) {
      const auto& name = call.method_name();
      if (name != "begin" && name != "poll" && name != "present" && name != "close") {
        reply->NotImplemented(); return;
      }
      const auto* args = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
      const auto id = args ? SessionId(*args) : std::nullopt;
      if (!id) { reply->Error("failed", "Expected a session id."); return; }
      if (name == "begin") {
        auto url = Text(*args, "url", kMaxUrl);
        auto profile = Text(*args, "profileDir", 32767 * 3);
        auto proxy = Text(*args, "proxy", 320);
        auto route = url ? ParseUrl(*url) : std::nullopt;
        auto flags = proxy ? ProxyArguments(*proxy) : std::nullopt;
        if (!route || !route->extra.empty() || !DetailPath(route->path) || !profile ||
            !ProfilePath(&*profile) || !flags) {
          reply->Error("failed", "Invalid verification session parameters."); return;
        }
        if (*id <= newest_id) { Cancelled(std::move(reply)); return; }
        newest_id = *id;
        auto next = std::make_shared<Session>(*id, owner, std::move(*route), std::move(*url));
        if (auto old = std::exchange(current, next)) old->Dispose();
        if (current == next) next->Start(std::move(reply), *profile, *flags);
        else Cancelled(std::move(reply));
      } else if (name == "close") {
        if (current && current->id == *id) {
          auto closing = std::move(current);
          closing->Dispose();
        }
        reply->Success();
      } else if (!current || current->id != *id) {
        Cancelled(std::move(reply));
      } else {
        const auto session = current;
        if (name == "poll") session->Poll(std::move(reply));
        else session->Present(std::move(reply));
      }
    });
  }
  ~Impl() {
    channel.SetMethodCallHandler(nullptr);
    if (current) current->Dispose();
  }
  HWND owner;
  flutter::MethodChannel<Value> channel;
  std::shared_ptr<Session> current;
  // Old begin/close calls cannot replace or alias a newer Dart session.
  int64_t newest_id = 0;
};

SiteDetailWebViewChannel::SiteDetailWebViewChannel(flutter::BinaryMessenger* messenger, HWND owner)
    : impl_(std::make_unique<Impl>(messenger, owner)) {}
SiteDetailWebViewChannel::~SiteDetailWebViewChannel() = default;
