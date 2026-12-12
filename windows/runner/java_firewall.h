#ifndef RUNNER_JAVA_FIREWALL_H_
#define RUNNER_JAVA_FIREWALL_H_

#include <windows.h>
#include <flutter/binary_messenger.h>

#include <memory>

// Own this object for the lifetime of the main Flutter engine. Work runs on a
// worker; replies are marshalled back to the platform thread. No firewall writes
// occur at registration, inspection, executable resolution, or opening Settings.
class JavaFirewallChannel {
 public:
  JavaFirewallChannel(flutter::BinaryMessenger* messenger, HWND owner);
  ~JavaFirewallChannel();
  JavaFirewallChannel(const JavaFirewallChannel&) = delete;
  JavaFirewallChannel& operator=(const JavaFirewallChannel&) = delete;

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};

// "xiugou/java_firewall": resolveProcessJava, inspect, repair, openSettings.
// repair is reserved for the explicit application's Allow and retry selection.
// It invokes UAC and never changes unrelated Java installations or global policy.
std::unique_ptr<JavaFirewallChannel> RegisterJavaFirewallChannel(
    flutter::BinaryMessenger* messenger, HWND owner);

#endif  // RUNNER_JAVA_FIREWALL_H_
