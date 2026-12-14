#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>
#include <optional>

#include "desktop_integration.h"
#include "native_playback_channel.h"
#include "process_job.h"
#include "java_firewall.h"
#include "webdav_secrets_channel.h"

#include "win32_window.h"
#include "window_corner_policy.h"
#include "window_fullscreen.h"

class SiteDetailWebViewChannel;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  LRESULT ResizeHitTest(HWND window, LPARAM point);
  static LRESULT CALLBACK ContentWindowProc(
      HWND window, UINT message, WPARAM wparam, LPARAM lparam,
      UINT_PTR subclass_id, DWORD_PTR data);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  bool custom_frame_client_ = false;
  WindowCornerPolicy corner_policy_;
  std::optional<COLORREF> region_background_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      background_channel_;
  void UnregisterBackgroundChannel();

  std::unique_ptr<DesktopIntegration> desktop_integration_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      desktop_integration_channel_;

  std::unique_ptr<native_playback::PlaybackChannel> native_playback_;
  std::unique_ptr<SiteDetailWebViewChannel> site_detail_webview_;
  std::unique_ptr<JavaFirewallChannel> java_firewall_;

  // Keeps the process-job channel alive for the lifetime of the engine.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      process_job_channel_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      webdav_secrets_channel_;

  // §52 一步式全屏；通道析构早于本对象（OnDestroy 里先清通道）。
  std::unique_ptr<WindowFullscreen> fullscreen_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      fullscreen_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
