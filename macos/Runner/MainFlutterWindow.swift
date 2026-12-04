import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var menuChannel: FlutterMethodChannel?
  private(set) var enabledMenuCommands = Set<String>()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "xiugou/macos_menu", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let window = self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "setEnabledCommands":
        guard let commands = call.arguments as? [String] else {
          result(FlutterError(code: "invalid_commands", message: nil, details: nil))
          return
        }
        window.enabledMenuCommands = Set(commands)
        result(nil)
      case "setAppearance":
        guard let dark = call.arguments as? Bool else {
          result(FlutterError(code: "invalid_appearance", message: nil, details: nil))
          return
        }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    menuChannel = channel
    super.awakeFromNib()
  }

  func sendMenuCommand(_ command: String) {
    guard enabledMenuCommands.contains(command) else { return }
    menuChannel?.invokeMethod(command, arguments: nil)
  }
}