#include "desktop_integration.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <set>
#include <utility>

#include "resource.h"

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;
constexpr UINT kTrayCallback = WM_APP + 0x451;
constexpr UINT kTrayIcon = 1;
constexpr UINT kMenuShow = 1;
constexpr UINT kMenuHide = 2;
constexpr UINT kMenuExit = 3;
// Application-owned RegisterHotKey IDs are 0x0000..0xBFFF. Never recycle,
// including failed attempts and destruction/recreation of this runner instance.
std::atomic<int> next_hotkey_id{1};
int AllocateHotkeyId() {
  int candidate = next_hotkey_id.load();
  while (candidate <= 0xBFFF) {
    if (next_hotkey_id.compare_exchange_weak(candidate, candidate + 1)) {
      return candidate;
    }
  }
  return 0;
}
Value ErrorValue(const std::optional<DWORD>& error) {
  return error ? Value(static_cast<int64_t>(*error)) : Value();
}
Value MessageValue(const std::string& message) {
  return message.empty() ? Value() : Value(message);
}
Map TrayMap(const DesktopTrayStatus& status) {
  return {{Value("available"), Value(status.available)},
          {Value("errorCode"), ErrorValue(status.error_code)},
          {Value("message"), MessageValue(status.message)}};
}
Map StateMap(const DesktopWindowState& state) {
  return {{Value("visible"), Value(state.visible)},
          {Value("minimized"), Value(state.minimized)},
          {Value("foreground"), Value(state.foreground)}};
}
Map RegistrationMap(const DesktopHotkeyRegistration& registration) {
  const auto& binding = registration.binding;
  return {{Value("action"), Value(binding.action)},
          {Value("key"), Value(binding.key)},
          {Value("control"), Value(binding.control)},
          {Value("alt"), Value(binding.alt)},
          {Value("shift"), Value(binding.shift)},
          {Value("registered"), Value(registration.registered)},
          {Value("token"), registration.registered ? Value(registration.token) : Value()},
          {Value("errorCode"), ErrorValue(registration.error_code)},
          {Value("message"), MessageValue(registration.message)}};
}
bool IsAction(const std::string& action) {
  return action == "playPause" || action == "previousEpisode" ||
         action == "nextEpisode" || action == "toggleWindow";
}
template <typename T>
const T* Field(const Map& map, const char* key) {
  const auto entry = map.find(Value(key));
  return entry == map.end() ? nullptr : std::get_if<T>(&entry->second);
}
}  // namespace

DesktopWin32Api DesktopWin32Api::System() {
  DesktopWin32Api api;
  api.register_hotkey = ::RegisterHotKey;
  api.unregister_hotkey = ::UnregisterHotKey;
  api.last_error = ::GetLastError;
  api.shell_notify = ::Shell_NotifyIconW;
  api.load_icon = [](UINT dpi) {
    const int size = MulDiv(16, static_cast<int>(dpi), 96);
    return static_cast<HICON>(::LoadImageW(::GetModuleHandleW(nullptr),
        MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, size, size, LR_DEFAULTCOLOR));
  };
  api.destroy_icon = ::DestroyIcon;
  api.create_menu = ::CreatePopupMenu;
  api.destroy_menu = ::DestroyMenu;
  api.append_menu = ::AppendMenuW;
  api.track_menu = [](HMENU menu, UINT flags, int x, int y, HWND window) {
    return static_cast<UINT>(::TrackPopupMenuEx(menu, flags, x, y, window, nullptr));
  };
  api.cursor_position = ::GetCursorPos;
  api.foreground_window = ::SetForegroundWindow;
  api.is_visible = ::IsWindowVisible;
  api.is_iconic = ::IsIconic;
  api.get_foreground = ::GetForegroundWindow;
  api.show_window = ::ShowWindow;
  api.get_placement = ::GetWindowPlacement;
  api.get_window_rect = ::GetWindowRect;
  api.get_window_long = ::GetWindowLongPtrW;
  api.set_window_long = ::SetWindowLongPtrW;
  api.set_window_pos = ::SetWindowPos;
  api.post_message = ::PostMessageW;
  api.register_message = ::RegisterWindowMessageW;
  api.window_dpi = [](HWND window) {
    const UINT dpi = ::GetDpiForWindow(window);
    return dpi == 0 ? 96u : dpi;
  };
  api.keyboard_layout = [] { return ::GetKeyboardLayout(0); };
  api.vk_key_scan = ::VkKeyScanExW;
  return api;
}

bool DesktopHotkeyBinding::operator==(const DesktopHotkeyBinding& other) const {
  return action == other.action && key == other.key && control == other.control &&
         alt == other.alt && shift == other.shift;
}

DesktopIntegration::DesktopIntegration(HWND window, DesktopWin32Api api, EventSink sink)
    : window_(window), api_(std::move(api)), sink_(std::move(sink)) {
  taskbar_created_ = api_.register_message(L"TaskbarCreated");
  CaptureWindowPlacement();
}
DesktopIntegration::~DesktopIntegration() { Dispose(); }

void DesktopIntegration::Emit(const Map& event) const {
  if (!disposed_ && sink_) sink_(event);
}
void DesktopIntegration::EmitWindowState(bool force) const {
  const auto state = GetWindowState();
  if (!force && last_emitted_state_ && *last_emitted_state_ == state) return;
  last_emitted_state_ = state;
  auto event = StateMap(state);
  event[Value("type")] = Value("windowState");
  Emit(event);
}
DesktopWindowState DesktopIntegration::GetWindowState() const {
  return {api_.is_visible(window_) != FALSE, api_.is_iconic(window_) != FALSE,
          api_.get_foreground() == window_};
}

void DesktopIntegration::CaptureWindowPlacement() {
  if (restoring_ || api_.is_iconic(window_)) return;
  WINDOWPLACEMENT placement{sizeof(WINDOWPLACEMENT)};
  if (!api_.get_placement(window_, &placement)) return;
  if (placement.showCmd == SW_SHOWMAXIMIZED) {
    RECT rect{};
    if (api_.get_window_rect(window_, &rect)) maximized_rect_ = rect;
  } else {
    maximized_rect_.reset();
  }
}

void DesktopIntegration::RestoreToTaskbar() {
  if (disposed_) return;
  tray_hidden_ = false;
  CaptureWindowPlacement();
  // No callback into Dart/minimize handlers. This command preserves placement,
  // restores a taskbar entry and explicitly avoids foreground activation.
  api_.show_window(window_, SW_SHOWMINNOACTIVE);
  EmitWindowState();
}
void DesktopIntegration::HideWindow() {
  if (disposed_) return;
  if (!tray_status_.available) {
    RestoreToTaskbar();
    return;
  }
  tray_hidden_ = true;
  CaptureWindowPlacement();
  api_.show_window(window_, SW_HIDE);
  EmitWindowState();
}
bool DesktopIntegration::ShowWindow(bool activate) {
  if (disposed_) return false;
  if (activate) {
    api_.show_window(window_, api_.is_iconic(window_) ? SW_RESTORE : SW_SHOW);
    api_.foreground_window(window_);
  } else {
    const bool iconic = api_.is_iconic(window_) != FALSE;
    WINDOWPLACEMENT placement{sizeof(WINDOWPLACEMENT)};
    if (iconic && !api_.get_placement(window_, &placement)) return false;
    const bool restore_maximized = iconic &&
        ((placement.flags & WPF_RESTORETOMAXIMIZED) != 0);
    if (restore_maximized && !maximized_rect_) {
      // Never guess geometry or silently lose maximized mode. Keep a visible,
      // nonactivating taskbar recovery entry and surface the failure to Dart.
      RestoreToTaskbar();
      return false;
    }
    const auto maximized_rect = maximized_rect_;
    restoring_ = true;
    api_.show_window(window_, iconic ? SW_SHOWNOACTIVATE : SW_SHOWNA);
    if (restore_maximized) {
      // There is no SW_MAXIMIZE_NOACTIVATE. First clear iconic state without
      // activation, then reinstate the same maximize style/rectangle. The frame
      // update retains Windows' maximized placement and normal restore geometry.
      const auto style = api_.get_window_long(window_, GWL_STYLE);
      api_.set_window_long(window_, GWL_STYLE, style | WS_MAXIMIZE);
      const auto& rect = *maximized_rect;
      api_.set_window_pos(window_, nullptr, rect.left, rect.top,
          rect.right - rect.left, rect.bottom - rect.top,
          SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    } else {
      api_.set_window_pos(window_, nullptr, 0, 0, 0, 0,
          SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    }
    restoring_ = false;
  }
  // Ownership survives failed shows: a window still hidden by the tray must
  // stay recoverable when the tray is disabled or its rebuild fails.
  tray_hidden_ = false;
  CaptureWindowPlacement();
  EmitWindowState();
  return true;
}

void DesktopIntegration::RemoveTray() {
  if (tray_added_) {
    tray_added_ = false;
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = kTrayIcon;
    api_.shell_notify(NIM_DELETE, &data);
  }
  if (icon_) {
    api_.destroy_icon(icon_);
    icon_ = nullptr;
  }
}
DesktopTrayStatus DesktopIntegration::RebuildTray(bool explorer_restarted) {
  if (explorer_restarted) tray_added_ = false;
  auto fail = [this](DWORD error, const char* message) {
    // Preserve the recovery entry before tearing down a previously working icon.
    if (tray_hidden_) RestoreToTaskbar();
    RemoveTray();
    tray_status_ = {false, error == ERROR_SUCCESS ? ERROR_GEN_FAILURE : error, message};
    auto event = TrayMap(tray_status_);
    event[Value("type")] = Value("trayState");
    Emit(event);
    return tray_status_;
  };
  if (!menu_) {
    menu_ = api_.create_menu();
    if (!menu_) return fail(api_.last_error(), "CreatePopupMenu failed");
    if (!api_.append_menu(menu_, MF_STRING, kMenuShow, L"显示窗口") ||
        !api_.append_menu(menu_, MF_STRING, kMenuHide, L"隐藏窗口") ||
        !api_.append_menu(menu_, MF_SEPARATOR, 0, nullptr) ||
        !api_.append_menu(menu_, MF_STRING, kMenuExit, L"退出")) {
      const DWORD error = api_.last_error();
      api_.destroy_menu(menu_);
      menu_ = nullptr;
      return fail(error, "AppendMenuW failed");
    }
  }
  HICON replacement = api_.load_icon(api_.window_dpi(window_));
  if (!replacement) return fail(api_.last_error(), "LoadImageW failed");
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayIcon;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayCallback;
  data.hIcon = replacement;
  wcscpy_s(data.szTip, L"修狗TV");
  const DWORD operation = tray_added_ ? NIM_MODIFY : NIM_ADD;
  if (!api_.shell_notify(operation, &data)) {
    const DWORD error = api_.last_error();
    api_.destroy_icon(replacement);
    return fail(error, "Shell_NotifyIconW add/modify failed");
  }
  tray_added_ = true;
  data.uVersion = NOTIFYICON_VERSION_4;
  if (!api_.shell_notify(NIM_SETVERSION, &data)) {
    const DWORD error = api_.last_error();
    // The shell may reference replacement until NIM_DELETE completes.
    const auto status = fail(error, "Shell_NotifyIconW version failed");
    api_.destroy_icon(replacement);
    return status;
  }
  if (icon_) api_.destroy_icon(icon_);
  icon_ = replacement;
  tray_status_ = {true, std::nullopt, {}};
  auto event = TrayMap(tray_status_);
  event[Value("type")] = Value("trayState");
  Emit(event);
  return tray_status_;
}
DesktopTrayStatus DesktopIntegration::SetTrayEnabled(bool enabled) {
  if (disposed_) return {false, ERROR_INVALID_HANDLE, "Desktop integration disposed"};
  if (enabled && tray_enabled_ && tray_status_.available) return tray_status_;
  tray_enabled_ = enabled;
  if (enabled) return RebuildTray(false);
  // Only a window this integration hid for the tray needs a taskbar recovery
  // entry. A never-shown window (before the first frame) must stay hidden.
  if (tray_hidden_) RestoreToTaskbar();
  RemoveTray();
  if (menu_) { api_.destroy_menu(menu_); menu_ = nullptr; }
  tray_status_ = {};
  auto event = TrayMap(tray_status_);
  event[Value("type")] = Value("trayState");
  Emit(event);
  return tray_status_;
}

bool DesktopIntegration::MapChord(const DesktopHotkeyBinding& binding,
                                  UINT* key, UINT* modifiers) const {
  if (!IsAction(binding.action) || (!binding.control && !binding.alt) ||
      binding.key == "escape" || binding.key == "f12" ||
      (binding.alt && binding.key == "f4") ||
      (binding.alt && !binding.control && binding.key == "space") ||
      (binding.control && binding.alt && binding.key == "delete")) return false;
  *modifiers = (binding.control ? MOD_CONTROL : 0u) |
               (binding.alt ? MOD_ALT : 0u) | (binding.shift ? MOD_SHIFT : 0u);
  const std::map<std::string, UINT> fixed = {
      {"space", VK_SPACE}, {"arrowLeft", VK_LEFT}, {"arrowRight", VK_RIGHT},
      {"arrowUp", VK_UP}, {"arrowDown", VK_DOWN}, {"pageUp", VK_PRIOR},
      {"pageDown", VK_NEXT}, {"home", VK_HOME}, {"end", VK_END},
      {"insert", VK_INSERT}, {"delete", VK_DELETE}, {"backspace", VK_BACK},
      {"numpadAdd", VK_ADD}, {"numpadSubtract", VK_SUBTRACT},
      {"numpadMultiply", VK_MULTIPLY}, {"numpadDivide", VK_DIVIDE},
      {"numpadDecimal", VK_DECIMAL}};
  const auto exact = fixed.find(binding.key);
  if (exact != fixed.end()) { *key = exact->second; return true; }
  if (binding.key.size() == 7 && binding.key.compare(0, 6, "numpad") == 0 &&
      binding.key[6] >= '0' && binding.key[6] <= '9') {
    *key = VK_NUMPAD0 + binding.key[6] - '0'; return true;
  }
  if (binding.key.size() >= 2 && binding.key[0] == 'f') {
    const auto number = binding.key.substr(1);
    if (number.size() <= 2 && number[0] >= '1' && number[0] <= '9' &&
        (number.size() == 1 || (number[1] >= '0' && number[1] <= '9'))) {
      const int value = std::stoi(number);
      if (value >= 1 && value <= 24) { *key = VK_F1 + value - 1; return true; }
    }
  }
  WCHAR character = 0;
  if (binding.key.size() == 4 && binding.key.compare(0, 3, "key") == 0 &&
      binding.key[3] >= 'A' && binding.key[3] <= 'Z') {
    character = static_cast<WCHAR>(binding.key[3] - 'A' + L'a');
  } else if (binding.key.size() == 6 && binding.key.compare(0, 5, "digit") == 0 &&
             binding.key[5] >= '0' && binding.key[5] <= '9') {
    character = static_cast<WCHAR>(binding.key[5]);
  } else {
    const std::map<std::string, WCHAR> punctuation = {
        {"minus", L'-'}, {"equal", L'='}, {"bracketLeft", L'['},
        {"bracketRight", L']'}, {"backslash", L'\\'}, {"semicolon", L';'},
        {"quote", L'\''}, {"comma", L','}, {"period", L'.'},
        {"slash", L'/'}, {"backquote", L'`'}};
    const auto found = punctuation.find(binding.key);
    if (found == punctuation.end()) return false;
    character = found->second;
  }
  const SHORT mapped = api_.vk_key_scan(character, api_.keyboard_layout());
  if (mapped == -1 || LOBYTE(mapped) == 0) return false;
  const UINT required = HIBYTE(mapped);
  // VkKeyScanEx returns Shift=1, Ctrl=2, Alt=4, unlike RegisterHotKey bits.
  // A binding is a user-visible chord. Do not silently add layout-required
  // modifiers, which would register a different chord from the reported one.
  const UINT requested = (binding.shift ? 1u : 0u) |
                         (binding.control ? 2u : 0u) |
                         (binding.alt ? 4u : 0u);
  if ((required & ~7u) != 0 || (required & ~requested) != 0) return false;
  *key = LOBYTE(mapped);
  return true;
}

std::vector<DesktopHotkeyRegistration> DesktopIntegration::ConfigureHotkeys(
    const std::vector<DesktopHotkeyBinding>& bindings) {
  hotkey_cleanup_error_.reset();
  struct Desired { DesktopHotkeyBinding binding; UINT key = 0, modifiers = 0; bool valid = false; };
  std::vector<Desired> desired;
  std::set<std::string> actions;
  std::set<std::pair<UINT, UINT>> chords;
  for (const auto& binding : bindings) {
    Desired item{binding};
    item.valid = MapChord(binding, &item.key, &item.modifiers);
    desired.push_back(item);
  }
  // Unregister every removed/changed chord before adding any replacements (also
  // supports swaps). Unchanged bindings keep their OS ID and cannot lose races.
  for (auto it = hotkeys_.begin(); it != hotkeys_.end();) {
    const auto& active = it->second;
    const auto same = std::find_if(desired.begin(), desired.end(), [&](const Desired& item) {
      return item.valid && item.binding == active.registration.binding &&
             item.key == active.key && item.modifiers == active.modifiers;
    });
    if (same == desired.end()) {
      if (api_.unregister_hotkey(window_, active.registration.token)) {
        it = hotkeys_.erase(it);
      } else {
        // The OS still owns this chord. Keep its token so capture, retry and
        // shutdown can attempt release again; never report an empty success.
        const DWORD error = api_.last_error();
        if (!hotkey_cleanup_error_) {
          hotkey_cleanup_error_ = error == ERROR_SUCCESS ? ERROR_GEN_FAILURE : error;
        }
        ++it;
      }
    } else { ++it; }
  }
  if (hotkey_cleanup_error_) return {};
  std::vector<DesktopHotkeyRegistration> result;
  for (const auto& item : desired) {
    DesktopHotkeyRegistration registration{item.binding, false, 0, {}, {}};
    if (disposed_) {
      registration.error_code = ERROR_INVALID_HANDLE;
      registration.message = "Desktop integration disposed";
    } else if (!item.valid) {
      registration.error_code = ERROR_INVALID_PARAMETER;
      registration.message = "Unsupported, reserved or unmappable global hotkey";
    } else if (!actions.insert(item.binding.action).second ||
               !chords.emplace(item.key, item.modifiers).second) {
      registration.error_code = ERROR_HOTKEY_ALREADY_REGISTERED;
      registration.message = "Equivalent native hotkey chord or duplicate action";
    } else {
      const auto existing = hotkeys_.find(item.binding.action);
      if (existing != hotkeys_.end()) {
        registration = existing->second.registration;
      } else {
        const int id = AllocateHotkeyId();
        if (id == 0) {
          registration.error_code = ERROR_NO_SYSTEM_RESOURCES;
          registration.message = "Non-reusable native hotkey IDs exhausted";
        } else if (!api_.register_hotkey(window_, id, item.modifiers | MOD_NOREPEAT, item.key)) {
          registration.error_code = api_.last_error();
          registration.message = "RegisterHotKey failed";
        } else {
          registration.registered = true;
          registration.token = id;
          hotkeys_.emplace(item.binding.action, ActiveHotkey{registration, item.key, item.modifiers});
        }
      }
    }
    result.push_back(registration);
  }
  return result;
}

void DesktopIntegration::OpenTrayMenu() {
  if (!tray_status_.available || !menu_) return;
  POINT cursor{};
  if (!api_.cursor_position(&cursor)) return;
  // Foreground is necessary for Windows to dismiss a notification-area menu;
  // this path runs only after explicit user menu interaction, never a hotkey.
  api_.foreground_window(window_);
  const UINT command = api_.track_menu(menu_, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                       cursor.x, cursor.y, window_);
  api_.post_message(window_, WM_NULL, 0, 0);
  const char* type = command == kMenuShow ? "trayShow" :
                     command == kMenuHide ? "trayHide" :
                     command == kMenuExit ? "trayExit" : nullptr;
  if (type) Emit({{Value("type"), Value(type)}});
}

std::optional<LRESULT> DesktopIntegration::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  if (disposed_) return std::nullopt;
  if (message == WM_HOTKEY) {
    for (const auto& entry : hotkeys_) {
      const auto& active = entry.second;
      if (wparam == static_cast<WPARAM>(active.registration.token) &&
          HIWORD(lparam) == active.key &&
          (static_cast<UINT>(LOWORD(lparam)) & ~static_cast<UINT>(MOD_NOREPEAT)) ==
              active.modifiers) {
        Emit({{Value("type"), Value("hotkey")},
              {Value("action"), Value(active.registration.binding.action)},
              {Value("token"), Value(active.registration.token)},
              {Value("key"), Value(active.registration.binding.key)},
              {Value("modifiers"), Value(static_cast<int>(active.modifiers))}});
        break;
      }
    }
    return 0;
  }
  if (taskbar_created_ != 0 && message == taskbar_created_) {
    if (tray_enabled_) RebuildTray(true);
    return 0;
  }
  if (message == WM_DPICHANGED) {
    if (tray_enabled_) RebuildTray(false);
    return std::nullopt; // Existing window layer owns the suggested rectangle.
  }
  if (message == kTrayCallback) {
    if (!tray_status_.available || HIWORD(lparam) != kTrayIcon) return 0;
    const UINT event = LOWORD(lparam);
    // v4 may report selection as NIN_SELECT/NIN_KEYSELECT (repacked LOWORD);
    // keep the documented WM_LBUTTONDBLCLK double-click path as well.
    if (event == WM_LBUTTONDBLCLK || event == NIN_SELECT || event == NIN_KEYSELECT) {
      Emit({{Value("type"), Value("trayShow")}});
    } else if (event == WM_CONTEXTMENU || event == WM_RBUTTONUP) {
      OpenTrayMenu();
    }
    return 0;
  }
  if (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) {
    // The message is authoritative: GetForegroundWindow may still report this
    // HWND during deactivation. Revoke Dart focus permission without waiting
    // for an unrelated size/show/position change or consuming normal input.
    const DesktopWindowState inactive{api_.is_visible(window_) != FALSE,
                                      api_.is_iconic(window_) != FALSE, false};
    if (!last_emitted_state_ || *last_emitted_state_ != inactive) {
      last_emitted_state_ = inactive;
      auto event = StateMap(inactive);
      event[Value("type")] = Value("windowState");
      Emit(event);
    }
  }
  if (message == WM_APPCOMMAND) {
    const int cmd = GET_APPCOMMAND_LPARAM(lparam);
    const char* action = nullptr;
    const char* command = nullptr;
    switch (cmd) {
      case APPCOMMAND_MEDIA_PLAY_PAUSE:
        action = "playPause";
        command = "playPause";
        break;
      case APPCOMMAND_MEDIA_PLAY:
        action = "playPause";
        command = "play";
        break;
      case APPCOMMAND_MEDIA_PAUSE:
        action = "playPause";
        command = "pause";
        break;
      case APPCOMMAND_MEDIA_NEXTTRACK:
        action = "nextEpisode";
        command = "nextEpisode";
        break;
      case APPCOMMAND_MEDIA_PREVIOUSTRACK:
        action = "previousEpisode";
        command = "previousEpisode";
        break;
      default:
        break;
    }
    if (action != nullptr) {
      Emit({{Value("type"), Value("mediaCommand")},
            {Value("action"), Value(action)},
            {Value("command"), Value(command)}});
      return TRUE;
    }
  }
  if (message == WM_SIZE || message == WM_SHOWWINDOW || message == WM_WINDOWPOSCHANGED) {
    if (message == WM_WINDOWPOSCHANGED && lparam != 0) {
      const auto* pos = reinterpret_cast<const WINDOWPOS*>(lparam);
      const bool move_only = (pos->flags & SWP_NOSIZE) != 0 &&
          (pos->flags & (SWP_SHOWWINDOW | SWP_HIDEWINDOW | SWP_FRAMECHANGED)) == 0;
      if (move_only) {
        return std::nullopt;
      }
    }
    CaptureWindowPlacement();
    EmitWindowState();
  }
  return std::nullopt;
}
bool DesktopIntegration::Dispose() {
  if (disposed_) return true;
  SetTrayEnabled(false);
  ConfigureHotkeys({});
  if (hotkey_cleanup_error_) return false;
  disposed_ = true;
  sink_ = nullptr;
  return true;
}

std::unique_ptr<flutter::MethodChannel<Value>> RegisterDesktopIntegrationChannel(
    flutter::BinaryMessenger* messenger, DesktopIntegration* integration) {
  auto channel = std::make_unique<flutter::MethodChannel<Value>>(
      messenger, "xiugou/desktop_integration", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([integration](const flutter::MethodCall<Value>& call,
      std::unique_ptr<flutter::MethodResult<Value>> result) {
    const auto* arguments = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
    if (!arguments) { result->Error("invalid_arguments", "Expected argument map"); return; }
    const auto& method = call.method_name();
    if (method == "setTrayEnabled") {
      const bool* enabled = Field<bool>(*arguments, "enabled");
      if (!enabled) { result->Error("invalid_arguments", "Expected enabled bool"); return; }
      result->Success(Value(TrayMap(integration->SetTrayEnabled(*enabled))));
    } else if (method == "configureHotkeys") {
      const auto* list = Field<List>(*arguments, "bindings");
      if (!list || list->size() > 4) { result->Error("invalid_arguments", "Expected up to four bindings"); return; }
      std::vector<DesktopHotkeyBinding> bindings;
      std::set<std::string> seen;
      for (const auto& value : *list) {
        const auto* map = std::get_if<Map>(&value);
        if (!map) { result->Error("invalid_arguments", "Expected binding map"); return; }
        const auto* action = Field<std::string>(*map, "action");
        const auto* key = Field<std::string>(*map, "key");
        const auto* control = Field<bool>(*map, "control");
        const auto* alt = Field<bool>(*map, "alt");
        const auto* shift = Field<bool>(*map, "shift");
        if (!action || !IsAction(*action) || !key || !control || !alt || !shift ||
            !seen.insert(*action).second) {
          result->Error("invalid_arguments", "Invalid binding fields or duplicate action"); return;
        }
        bindings.push_back({*action, *key, *control, *alt, *shift});
      }
      List registrations;
      for (const auto& item : integration->ConfigureHotkeys(bindings)) {
        registrations.emplace_back(RegistrationMap(item));
      }
      if (const auto error = integration->hotkey_cleanup_error()) {
        result->Error("hotkey_cleanup_failed", "UnregisterHotKey failed",
                      Value(static_cast<int64_t>(*error)));
        return;
      }
      result->Success(Value(registrations));
    } else if (method == "getWindowState") {
      result->Success(Value(StateMap(integration->GetWindowState())));
    } else if (method == "showWindow") {
      const auto* activate = Field<bool>(*arguments, "activate");
      if (!activate) { result->Error("invalid_arguments", "Expected activate bool"); return; }
      if (!integration->ShowWindow(*activate)) {
        result->Error("window_restore_failed", "Window placement could not be restored without activation");
      } else { result->Success(); }
    } else if (method == "hideWindow") {
      integration->HideWindow(); result->Success();
    } else if (method == "restoreToTaskbar") {
      integration->RestoreToTaskbar(); result->Success();
    } else if (method == "dispose") {
      if (!integration->Dispose()) {
        result->Error("hotkey_cleanup_failed", "UnregisterHotKey failed during disposal",
                      Value(static_cast<int64_t>(*integration->hotkey_cleanup_error())));
      } else { result->Success(); }
    } else { result->NotImplemented(); }
  });
  return channel;
}
