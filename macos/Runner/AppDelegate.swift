import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // The tray's "Hide window" orders the only window out. With `true` here
  // macOS then ended the whole app (exit 0), so the tray menu could never
  // bring the window back. A Mac app keeps running without windows anyway;
  // Quit in the tray menu or Cmd+Q ends it.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // A click on the Dock icon while the window is hidden shows it again.
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      for window in sender.windows where window.canBecomeMain {
        window.makeKeyAndOrderFront(self)
      }
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
