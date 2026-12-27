import ShortcutRecorder
import AppKit
import ApplicationServices

class AppDelegate: NSObject, NSApplicationDelegate {
  static var shared: AppDelegate!
  var shortcutMonitor: GlobalShortcutMonitor?
  
  override init() {
    super.init()
    AppDelegate.shared = self
    self.shortcutMonitor = GlobalShortcutMonitor()
  }
  
  /// Process-wide cap on each Accessibility call to another app (macOS default: 6 s).
  /// Hit tests and gesture setup run on the main thread, where the mouse event tap also runs,
  /// so a hung app under the pointer would otherwise stall mouse input system-wide.
  static let accessibilityTimeout: Float = 0.5

  func applicationDidFinishLaunching(_ notification: Notification) {
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.accessibilityTimeout)
    let _ = ShortcutsManager.shared // immediately register shortcuts so we won't wait for the UI
    MouseChordActionManager.shared.updateSubscriptions()
    let _ = GlobalToggleManager.shared
    let _ = CursorManager.shared
  }
  
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    UserDefaults.standard.set(true, forKey: "showMenuBarIcon")
    return true
  }
  
  func applicationWillTerminate(_ notification: Notification) {
    shortcutMonitor?.removeAllActions()
    ShortcutsManager.shared.cleanupAllShortcuts()
    MouseChordActionManager.shared.cleanup()
    GlobalToggleManager.shared.cleanup()
    CursorManager.shared.cleanup()
  }
}
