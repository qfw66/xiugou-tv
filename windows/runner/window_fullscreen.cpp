#include "window_fullscreen.h"

#include <flutter/standard_method_codec.h>

#include <variant>

namespace {
bool SetStyle(HWND window, LONG_PTR style) {
  ::SetLastError(ERROR_SUCCESS);
  return ::SetWindowLongPtr(window, GWL_STYLE, style) != 0 ||
         ::GetLastError() == ERROR_SUCCESS;
}

bool ApplyFrame(HWND window, const RECT& rect) {
  // 不改 Z 序：保留 WS_EX_TOPMOST，也不抢焦点。
  return ::SetWindowPos(window, nullptr, rect.left, rect.top,
                        rect.right - rect.left, rect.bottom - rect.top,
                        SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE |
                            SWP_FRAMECHANGED) != FALSE;
}
}  // namespace

void WindowFullscreen::SetFullScreen(bool value) {
  if (value == fullscreen_ || window_ == nullptr) return;

  if (value) {
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(placement);
    RECT rect{};
    if (::IsIconic(window_) || !::GetWindowPlacement(window_, &placement) ||
        !::GetWindowRect(window_, &rect) ||
        !::GetMonitorInfo(::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST),
                          &monitor)) {
      return;
    }
    const auto style = ::GetWindowLongPtr(window_, GWL_STYLE);
    if (!SetStyle(window_, style & ~WS_OVERLAPPEDWINDOW)) return;
    saved_style_ = style;
    saved_rect_ = rect;
    saved_placement_ = placement;
    fullscreen_ = true;
    if (!ApplyFrame(window_, monitor.rcMonitor)) {
      fullscreen_ = false;
      SetStyle(window_, saved_style_);
      ApplyFrame(window_, saved_rect_);
    }
    return;
  }

  RECT fullscreen_rect{};
  if (!::GetWindowRect(window_, &fullscreen_rect)) return;
  const auto fullscreen_style = ::GetWindowLongPtr(window_, GWL_STYLE);
  WINDOWPLACEMENT placement{};
  placement.length = sizeof(placement);
  const bool restore_placement = !::GetWindowPlacement(window_, &placement) ||
      placement.showCmd != saved_placement_.showCmd ||
      (saved_placement_.showCmd == SW_SHOWMAXIMIZED &&
       !::EqualRect(&placement.rcNormalPosition, &saved_placement_.rcNormalPosition));

  fullscreen_ = false;
  if (SetStyle(window_, saved_style_) &&
      (!restore_placement || ::SetWindowPlacement(window_, &saved_placement_)) &&
      ApplyFrame(window_, saved_rect_)) {
    return;
  }
  fullscreen_ = true;
  SetStyle(window_, fullscreen_style);
  ApplyFrame(window_, fullscreen_rect);
}

std::optional<LRESULT> WindowFullscreen::HandleMessage(UINT message,
                                                       WPARAM wparam,
                                                       LPARAM /*lparam*/) {
  if (!fullscreen_) return std::nullopt;
  if (message == WM_NCCALCSIZE && wparam) return 0;
  if (message == WM_SYSCOMMAND) {
    const auto command = wparam & 0xfff0;
    if (command == SC_MOVE || command == SC_SIZE || command == SC_MAXIMIZE ||
        (command == SC_RESTORE && !::IsIconic(window_))) {
      return 0;
    }
  }
  return std::nullopt;
}

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterWindowFullscreenChannel(flutter::BinaryMessenger* messenger,
                                WindowFullscreen* fullscreen) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "xiugou/window_fullscreen",
          &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [fullscreen](
          const flutter::MethodCall<flutter::EncodableValue>& call,
          std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
              result) {
        if (call.method_name() == "isFullScreen") {
          result->Success(flutter::EncodableValue(fullscreen->IsFullScreen()));
          return;
        }
        if (call.method_name() != "setFullScreen") {
          result->NotImplemented();
          return;
        }
        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (args == nullptr) {
          result->Error("bad_args", "需要 {isFullScreen: bool}");
          return;
        }
        auto it = args->find(flutter::EncodableValue("isFullScreen"));
        const bool* value =
            it == args->end() ? nullptr : std::get_if<bool>(&it->second);
        if (value == nullptr) {
          result->Error("bad_args", "isFullScreen 必须是 bool");
          return;
        }
        fullscreen->SetFullScreen(*value);
        result->Success(flutter::EncodableValue(fullscreen->IsFullScreen()));
      });
  return channel;
}
