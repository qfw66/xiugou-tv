#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "site_detail_webview_channel.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  if (desktop_integration_channel_) {
    desktop_integration_channel_->SetMethodCallHandler(nullptr);
    desktop_integration_channel_.reset();
  }
  desktop_integration_.reset();
  site_detail_webview_.reset();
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
  webdav_secrets_channel_ =
      RegisterWebDavSecretsChannel(flutter_controller_->engine()->messenger());
  fullscreen_ = std::make_unique<WindowFullscreen>(GetHandle());
  fullscreen_channel_ = RegisterWindowFullscreenChannel(
      flutter_controller_->engine()->messenger(), fullscreen_.get());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Drop native channels while their engine and messenger are still alive.
  if (desktop_integration_channel_) {
    desktop_integration_channel_->SetMethodCallHandler(nullptr);
    desktop_integration_channel_.reset();
  }
  desktop_integration_.reset();
  site_detail_webview_.reset();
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

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // §52：全屏期间的 WM_NCCALCSIZE 必须先于 window_manager 插件处理。
  if (fullscreen_) {
    if (auto handled = fullscreen_->HandleMessage(message, wparam, lparam)) {
      return *handled;
    }
  }

  if (message == WM_TIMER && native_playback_ && native_playback_->HandleTimer(wparam)) return 0;

  if (desktop_integration_) {
    if (auto handled = desktop_integration_->HandleMessage(message, wparam, lparam)) {
      return *handled;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    auto* client_rect = IsSystemOutlineHidden() && message == WM_NCCALCSIZE &&
                                wparam && lparam
                            ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                            : nullptr;
    const LONG original_top = client_rect ? client_rect->top : 0;
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      // window_manager 隐藏标题栏后仍给还原态留 1px 顶边；关闭系统描边时让
      // 客户区填满该行。不要改插件为最大化或边缘缩放保留的其它尺寸。
      if (*result == 0 && client_rect && !::IsZoomed(hwnd) &&
          client_rect->top == original_top + 1) {
        client_rect->top = original_top;
      }
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      // S48: the controller may already be released during teardown.
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
