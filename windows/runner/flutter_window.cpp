#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <optional>
#include <windowsx.h>
#include <commctrl.h>

#include "flutter/generated_plugin_registrant.h"
#include "site_detail_webview_channel.h"
#include "window_client_geometry.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  UnregisterBackgroundChannel();
  if (desktop_integration_channel_) {
    desktop_integration_channel_->SetMethodCallHandler(nullptr);
    desktop_integration_channel_.reset();
  }
  desktop_integration_.reset();
  site_detail_webview_.reset();
  java_firewall_.reset();
  native_playback_.reset();
  if (webdav_secrets_channel_) {
    webdav_secrets_channel_->SetMethodCallHandler(nullptr);
    webdav_secrets_channel_.reset();
  }
  // S48: safety net. ~unique_ptr does not null the pointer before deleting,
  // so messages arriving during teardown would reach a half-destroyed
  // controller; reset() nulls first, so MessageHandler sees nullptr.
  flutter_controller_.reset();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  auto* engine = flutter_controller_->engine();
  desktop_integration_ = std::make_unique<DesktopIntegration>(
      GetHandle(), DesktopWin32Api::System(),
      [this](const flutter::EncodableMap& event) {
        if (desktop_integration_channel_) {
          desktop_integration_channel_->InvokeMethod(
              "onEvent", std::make_unique<flutter::EncodableValue>(event));
        }
      });
  desktop_integration_channel_ = RegisterDesktopIntegrationChannel(
      engine->messenger(), desktop_integration_.get());
  native_playback_ = std::make_unique<native_playback::PlaybackChannel>(
      engine->messenger(), engine->GetRegistrarForPlugin("XiugouNativePlayback"), GetHandle());
  site_detail_webview_ =
      std::make_unique<SiteDetailWebViewChannel>(engine->messenger(), GetHandle());
  process_job_channel_ =
      RegisterProcessJobChannel(flutter_controller_->engine()->messenger());
  java_firewall_ = RegisterJavaFirewallChannel(engine->messenger(), GetHandle());
  webdav_secrets_channel_ =
      RegisterWebDavSecretsChannel(flutter_controller_->engine()->messenger());
  fullscreen_ = std::make_unique<WindowFullscreen>(GetHandle());
  fullscreen_channel_ = RegisterWindowFullscreenChannel(
      flutter_controller_->engine()->messenger(), fullscreen_.get());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  if (!::SetWindowSubclass(flutter_controller_->view()->GetNativeWindow(),
                           ContentWindowProc, 1,
                           reinterpret_cast<DWORD_PTR>(this))) {
    return false;
  }
  corner_policy_.Update(GetHandle(), false);
  using Value = flutter::EncodableValue;
  background_channel_ = std::make_unique<flutter::MethodChannel<Value>>(
      engine->messenger(), "xiugou/window_background",
      &flutter::StandardMethodCodec::GetInstance());
  background_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<Value>& call,
             std::unique_ptr<flutter::MethodResult<Value>> result) {
        if (call.method_name() == "enableCornerAlpha") {
          const bool enabled = ShouldExtendClientIntoFrame() &&
              corner_policy_.EnableAlpha(GetHandle(),
                                         fullscreen_ && fullscreen_->IsFullScreen());
          result->Success(Value(enabled ? kWindowCornerRadiusDip : 0));
          return;
        }
        if (call.method_name() != "setRegionBackground") {
          result->NotImplemented();
          return;
        }
        if (!corner_policy_.UsesRegionFallback()) {
          result->Success(Value(false));
          return;
        }
        const auto* rgb =
            call.arguments() ? std::get_if<int32_t>(call.arguments()) : nullptr;
        if (!rgb || *rgb < 0 || *rgb > 0xffffff) {
          result->Error("invalid_color", "Expected 24-bit RGB");
          return;
        }
        const COLORREF color = RGB(*rgb >> 16, *rgb >> 8, *rgb);
        if (region_background_ != color && GetHandle()) {
          region_background_ = color;
          ::InvalidateRect(GetHandle(), nullptr, TRUE);
        }
        result->Success(Value(true));
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::UnregisterBackgroundChannel() {
  if (background_channel_) {
    background_channel_->SetMethodCallHandler(nullptr);
    background_channel_.reset();
  }
  region_background_.reset();
}

void FlutterWindow::OnDestroy() {
  // Drop native channels while their engine and messenger are still alive.
  UnregisterBackgroundChannel();
  if (desktop_integration_channel_) {
    desktop_integration_channel_->SetMethodCallHandler(nullptr);
    desktop_integration_channel_.reset();
  }
  desktop_integration_.reset();
  site_detail_webview_.reset();
  java_firewall_.reset();
  native_playback_.reset();
  if (webdav_secrets_channel_) {
    webdav_secrets_channel_->SetMethodCallHandler(nullptr);
    webdav_secrets_channel_.reset();
  }
  process_job_channel_ = nullptr;
  fullscreen_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::ResizeHitTest(HWND hwnd, LPARAM point) {
  if (!custom_frame_client_ || !ShouldExtendClientIntoFrame() || ::IsZoomed(hwnd) ||
      (fullscreen_ && fullscreen_->IsFullScreen()) ||
      !(::GetWindowLongPtr(hwnd, GWL_STYLE) & WS_THICKFRAME)) {
    return HTCLIENT;
  }
  RECT window{};
  if (!::GetWindowRect(hwnd, &window)) return HTCLIENT;
  const UINT dpi = ::GetDpiForWindow(hwnd);
  const int padding = ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
  return HiddenCaptionResizeHit(
      window, POINT{GET_X_LPARAM(point), GET_Y_LPARAM(point)},
      ::GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + padding,
      ::GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + padding);
}

LRESULT CALLBACK FlutterWindow::ContentWindowProc(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
    UINT_PTR subclass_id, DWORD_PTR data) {
  auto* window = reinterpret_cast<FlutterWindow*>(data);
  if (message == WM_NCDESTROY) {
    ::RemoveWindowSubclass(hwnd, ContentWindowProc, subclass_id);
  } else if (message == WM_NCHITTEST &&
             window->ResizeHitTest(window->GetHandle(), lparam) != HTCLIENT) {
    // Let the parent perform native resize handling for the shared thread.
    return HTTRANSPARENT;
  }
  return ::DefSubclassProc(hwnd, message, wparam, lparam);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_ERASEBKGND && region_background_ && wparam) {
    // The host DC respects both the rounded region and WS_CLIPCHILDREN.
    HDC dc = reinterpret_cast<HDC>(wparam);
    RECT client{};
    if (::GetClientRect(hwnd, &client)) {
      const COLORREF previous = ::SetDCBrushColor(dc, *region_background_);
      if (previous != CLR_INVALID) {
        const int painted = ::FillRect(
            dc, &client, static_cast<HBRUSH>(::GetStockObject(DC_BRUSH)));
        ::SetDCBrushColor(dc, previous);
        if (painted) return 1;
      }
    }
  }

  // Keep the Flutter HWND flush with the host client before plugins can consume
  // the size message or publish a window-state change to Dart.
  const bool resize_content = message == WM_SIZE && wparam != SIZE_MINIMIZED;
  if (resize_content) {
    Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }
  const bool pos_move_only =
      message == WM_WINDOWPOSCHANGED && lparam != 0 &&
      ((reinterpret_cast<const WINDOWPOS*>(lparam)->flags & SWP_NOSIZE) != 0) &&
      ((reinterpret_cast<const WINDOWPOS*>(lparam)->flags &
        (SWP_SHOWWINDOW | SWP_HIDEWINDOW | SWP_FRAMECHANGED)) == 0);
  if (!pos_move_only &&
      (message == WM_SIZE || message == WM_WINDOWPOSCHANGED ||
       message == WM_DPICHANGED || message == WM_DWMCOMPOSITIONCHANGED ||
       message == WM_THEMECHANGED)) {
    corner_policy_.Update(hwnd, fullscreen_ && fullscreen_->IsFullScreen(),
                          message == WM_DWMCOMPOSITIONCHANGED ||
                              message == WM_THEMECHANGED);
  }

  // §52：全屏期间的 WM_NCCALCSIZE 必须先于 window_manager 插件处理。
  if (fullscreen_) {
    if (auto handled = fullscreen_->HandleMessage(message, wparam, lparam)) {
      return *handled;
    }
  }

  if (message == WM_NCHITTEST) {
    const auto hit = ResizeHitTest(hwnd, lparam);
    if (hit != HTCLIENT) return hit;
  }

  if (message == WM_TIMER && native_playback_ && native_playback_->HandleTimer(wparam)) return 0;

  if (desktop_integration_) {
    if (auto handled = desktop_integration_->HandleMessage(message, wparam, lparam)) {
      return *handled;
    }
  }

  if (flutter_controller_) {
    auto* client_rect = message == WM_NCCALCSIZE && wparam && lparam
                            ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                            : nullptr;
    // WM_NCCALCSIZE enters with the proposed outer window rectangle here.
    // Capture it before window_manager can replace rgrc[0] with its client rect.
    const RECT window_rect = client_rect ? *client_rect : RECT{};
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (client_rect) {
      custom_frame_client_ = false;
      const LONG_PTR style = ::GetWindowLongPtr(hwnd, GWL_STYLE);
      const bool hidden_caption =
          IsHiddenCaptionPluginResult(result.has_value(), result.value_or(0), style);
      if (hidden_caption) {
        const bool maximized = ::IsZoomed(hwnd) != FALSE;
        RECT work_area{};
        bool has_work_area = !maximized;
        if (maximized) {
          MONITORINFO monitor_info{};
          monitor_info.cbSize = sizeof(monitor_info);
          const HMONITOR monitor = ::MonitorFromRect(
              &window_rect, MONITOR_DEFAULTTONEAREST);
          has_work_area = monitor &&
                          ::GetMonitorInfo(monitor, &monitor_info) != FALSE;
          if (has_work_area) work_area = monitor_info.rcWork;
        }
        if (has_work_area) {
          UINT dpi = ::GetDpiForWindow(hwnd);
          if (dpi == 0) dpi = USER_DEFAULT_SCREEN_DPI;
          const int border_x = ::GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
                               ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
          const int border_y = ::GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) +
                               ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
          const bool extend_client = ShouldExtendClientIntoFrame();
          custom_frame_client_ = CalculateHiddenCaptionClientRect(
              window_rect, work_area, maximized, extend_client, border_x,
              border_y, client_rect) && !maximized && extend_client;
        }
      }
    }
    // Preserve results from every Flutter/plugin message path, not only NCCALCSIZE.
    if (result) return *result;
  }

  switch (message) {
    case WM_FONTCHANGE:
      // S48: the controller may already be released during teardown.
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  if (resize_content) return 0;
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
