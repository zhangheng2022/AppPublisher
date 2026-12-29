import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate, NSWindowDelegate {
  private var statusItem: NSStatusItem?

  override func applicationDidFinishLaunching(_ notification: Notification) {
    guard let window = mainFlutterWindow,
          let controller = window.contentViewController as? FlutterViewController else { return }

    let channel = FlutterMethodChannel(
      name: "app_publisher/window", binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "restore" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.restore()
      result(nil)
    }

    window.delegate = self
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    guard let button = item.button else { return }
    button.image = NSApp.applicationIconImage
    button.imageScaling = .scaleProportionallyDown
    button.toolTip = "AppPublisher"
    button.setAccessibilityLabel("AppPublisher")
    let menu = NSMenu()
    menu.addItem(withTitle: "显示主窗口", action: #selector(restore), keyEquivalent: "")
      .target = self
    menu.addItem(.separator())
    menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)),
                 keyEquivalent: "q").target = NSApp
    item.menu = menu
    statusItem = item
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if statusItem?.isVisible == true {
      sender.orderOut(nil)
    } else {
      sender.miniaturize(nil)
    }
    return false
  }

  @objc private func restore() {
    NSApp.activate(ignoringOtherApps: true)
    if mainFlutterWindow?.isMiniaturized == true {
      mainFlutterWindow?.deminiaturize(nil)
    }
    mainFlutterWindow?.makeKeyAndOrderFront(nil)
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    restore()
    return false
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
