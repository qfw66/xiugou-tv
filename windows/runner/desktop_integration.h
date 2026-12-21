#ifndef RUNNER_DESKTOP_INTEGRATION_H_
#define RUNNER_DESKTOP_INTEGRATION_H_

#include <windows.h>
#include <shellapi.h>
#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

// Only OS effects cross this seam; mapping, lifetime and message validation stay
// in DesktopIntegration and are shared by the runner and standalone tests.
struct DesktopWin32Api {
  std::function<BOOL(HWND, int, UINT, UINT)> register_hotkey;
  std::function<BOOL(HWND, int)> unregister_hotkey;
  std::function<DWORD()> last_error;
  std::function<BOOL(DWORD, NOTIFYICONDATAW*)> shell_notify;
  std::function<HICON(UINT)> load_icon;
  std::function<BOOL(HICON)> destroy_icon;
  std::function<HMENU()> create_menu;
  std::function<BOOL(HMENU)> destroy_menu;
  std::function<BOOL(HMENU, UINT, UINT_PTR, LPCWSTR)> append_menu;
  std::function<UINT(HMENU, UINT, int, int, HWND)> track_menu;
  std::function<BOOL(POINT*)> cursor_position;
  std::function<BOOL(HWND)> foreground_window;
  std::function<BOOL(HWND)> is_visible;
  std::function<BOOL(HWND)> is_iconic;
  std::function<HWND()> get_foreground;
  std::function<BOOL(HWND, int)> show_window;
  std::function<BOOL(HWND, WINDOWPLACEMENT*)> get_placement;
  std::function<BOOL(HWND, RECT*)> get_window_rect;
  std::function<LONG_PTR(HWND, int)> get_window_long;
  std::function<LONG_PTR(HWND, int, LONG_PTR)> set_window_long;
  std::function<BOOL(HWND, HWND, int, int, int, int, UINT)> set_window_pos;
  std::function<BOOL(HWND, UINT, WPARAM, LPARAM)> post_message;
  std::function<UINT(LPCWSTR)> register_message;
  std::function<UINT(HWND)> window_dpi;
  std::function<HKL()> keyboard_layout;
  std::function<SHORT(WCHAR, HKL)> vk_key_scan;
  static DesktopWin32Api System();
};

struct DesktopHotkeyBinding {
  std::string action;
  std::string key;
  bool control = false;
  bool alt = false;
  bool shift = false;
  bool operator==(const DesktopHotkeyBinding& other) const;
};
struct DesktopHotkeyRegistration {
  DesktopHotkeyBinding binding;
  bool registered = false;
  int token = 0;
  std::optional<DWORD> error_code;
  std::string message;
};
struct DesktopTrayStatus {
  bool available = false;
  std::optional<DWORD> error_code;
  std::string message;
};
struct DesktopWindowState {
  bool visible = false;
  bool minimized = false;
  bool foreground = false;
  bool operator==(const DesktopWindowState& other) const {
    return visible == other.visible &&
           minimized == other.minimized &&
           foreground == other.foreground;
  }
  bool operator!=(const DesktopWindowState& other) const {
    return !(*this == other);
  }
};

class DesktopIntegration {
 public:
  using EventSink = std::function<void(const flutter::EncodableMap&)>;
  explicit DesktopIntegration(HWND window,
      DesktopWin32Api api = DesktopWin32Api::System(), EventSink sink = nullptr);
  ~DesktopIntegration();
  DesktopIntegration(const DesktopIntegration&) = delete;
  DesktopIntegration& operator=(const DesktopIntegration&) = delete;
  DesktopTrayStatus SetTrayEnabled(bool enabled);
  std::vector<DesktopHotkeyRegistration> ConfigureHotkeys(
      const std::vector<DesktopHotkeyBinding>& bindings);
  DesktopWindowState GetWindowState() const;
  bool ShowWindow(bool activate);
  void HideWindow();
  void RestoreToTaskbar();
  bool Dispose();
  std::optional<DWORD> hotkey_cleanup_error() const { return hotkey_cleanup_error_; }
  std::optional<LRESULT> HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  struct ActiveHotkey {
    DesktopHotkeyRegistration registration;
    UINT key;
    UINT modifiers;
  };
  HWND window_;
  DesktopWin32Api api_;
  EventSink sink_;
  bool disposed_ = false;
  bool restoring_ = false;
  std::optional<RECT> maximized_rect_;
  bool tray_enabled_ = false;
  bool tray_added_ = false;
  // True only while this integration hid the window on behalf of an available
  // tray icon. "Not visible" also happens before the first frame, which must
  // never be turned into a minimize.
  bool tray_hidden_ = false;
  HICON icon_ = nullptr;
  HMENU menu_ = nullptr;
  UINT taskbar_created_ = 0;
  DesktopTrayStatus tray_status_;
  std::map<std::string, ActiveHotkey> hotkeys_;
  std::optional<DWORD> hotkey_cleanup_error_;
  mutable std::optional<DesktopWindowState> last_emitted_state_;
  DesktopTrayStatus RebuildTray(bool explorer_restarted);
  void RemoveTray();
  void CaptureWindowPlacement();
  void Emit(const flutter::EncodableMap& event) const;
  void EmitWindowState(bool force = false) const;
  void OpenTrayMenu();
  bool MapChord(const DesktopHotkeyBinding& binding, UINT* key, UINT* modifiers) const;
};

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterDesktopIntegrationChannel(flutter::BinaryMessenger* messenger,
                                 DesktopIntegration* integration);

#endif  // RUNNER_DESKTOP_INTEGRATION_H_
