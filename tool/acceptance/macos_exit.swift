import Cocoa

// Loaded only by desktop_exit.dart in the isolated debug bundle.
private var editor: NSWindow?
private var saved = false

@_cdecl("driveWindow")
public func driveWindow(_ step: Int32) {
  if step == 3 {
    if Thread.isMainThread { saved = true } else { DispatchQueue.main.sync { saved = true } }
    return
  }
  DispatchQueue.main.async {
    switch step {
    case 1:
      guard let window = NSApp.windows.first(where: {
        $0.isVisible && $0.contentViewController != nil && $0.canBecomeKey
      }) else { exit(11) }
      editor = window
      NotificationCenter.default.addObserver(
        forName: NSApplication.willTerminateNotification, object: nil, queue: .main
      ) { _ in
        if !saved { exit(12) }
      }
      window.performClose(nil)
      guard !window.isVisible || window.isMiniaturized else { exit(13) }
      // The status menu's Quit item sends terminate: to NSApp.
      NSApp.terminate(nil)
    case 2:
      guard let window = editor, window.isVisible, window.isKeyWindow,
            !window.isMiniaturized else { exit(14) }
      NSApp.terminate(nil)
    default:
      exit(15)
    }
  }
}
