#ifndef RUNNER_SITE_DETAIL_WEBVIEW_CHANNEL_H_
#define RUNNER_SITE_DETAIL_WEBVIEW_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>

class SiteDetailWebViewChannel {
 public:
  SiteDetailWebViewChannel(flutter::BinaryMessenger* messenger, HWND owner);
  ~SiteDetailWebViewChannel();

  SiteDetailWebViewChannel(const SiteDetailWebViewChannel&) = delete;
  SiteDetailWebViewChannel& operator=(const SiteDetailWebViewChannel&) = delete;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_SITE_DETAIL_WEBVIEW_CHANNEL_H_
