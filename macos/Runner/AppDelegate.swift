import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate, NSMenuItemValidation {
  private var xiugouWindow: MainFlutterWindow? { mainFlutterWindow as? MainFlutterWindow }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    let enabled = xiugouWindow?.enabledMenuCommands ?? []
    switch menuItem.action {
    case #selector(showMacAbout(_:)): return enabled.contains("about")
    case #selector(showMacSettings(_:)): return enabled.contains("settings")
    case #selector(focusMacSearch(_:)): return enabled.contains("search")
    default: return true
    }
  }

  @IBAction func showMacAbout(_ sender: Any?) { xiugouWindow?.sendMenuCommand("about") }
  @IBAction func showMacSettings(_ sender: Any?) { xiugouWindow?.sendMenuCommand("settings") }
  @IBAction func focusMacSearch(_ sender: Any?) { xiugouWindow?.sendMenuCommand("search") }

  @IBAction func quitMacApp(_ sender: Any?) {
    guard let window = xiugouWindow else {
      NSApp.terminate(sender)
      return
    }
    window.performClose(sender)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
