import AppKit

extension Notification.Name {
  static let swiftShiftEnabledDidChange = Notification.Name("swiftShiftEnabledDidChange")
}

final class GlobalToggleManager {
  static let shared = GlobalToggleManager()
  private let toggleShortcutKey = "GlobalToggle_keyboardShortcut"
  private var monitors: [Any] = []

  var isEnabled: Bool {
    PreferencesManager.isSwiftShiftEnabled
  }

  var toggleShortcut: KeyboardShortcut? {
    guard let data = UserDefaults.standard.data(forKey: toggleShortcutKey) else { return nil }
    return try? JSONDecoder().decode(KeyboardShortcut.self, from: data)
  }

  private init() {
    registerToggleShortcutMonitors()
  }

  func setEnabled(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: PreferenceKey.swiftShiftEnabled.rawValue)
    ShortcutsManager.shared.applyEnabledState()
    NotificationCenter.default.post(name: .swiftShiftEnabledDidChange, object: nil)
  }

  func toggle() {
    setEnabled(!isEnabled)
  }

  func saveToggleShortcut(_ shortcut: KeyboardShortcut?) {
    if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
      UserDefaults.standard.set(data, forKey: toggleShortcutKey)
    } else {
      UserDefaults.standard.removeObject(forKey: toggleShortcutKey)
    }
    registerToggleShortcutMonitors()
  }

  func cleanup() {
    removeMonitors()
  }

  private func registerToggleShortcutMonitors() {
    removeMonitors()
    guard let shortcut = toggleShortcut, !shortcut.isModifierOnly else { return }

    if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
      self?.toggleIfMatching(event, shortcut)
    }) {
      monitors.append(monitor)
    }

    if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
      guard let self, !self.isRecordingShortcut(in: event), self.toggleIfMatching(event, shortcut) else { return event }
      return nil
    }) {
      monitors.append(monitor)
    }
  }

  @discardableResult
  private func toggleIfMatching(_ event: NSEvent, _ shortcut: KeyboardShortcut) -> Bool {
    guard !event.isARepeat, Self.matches(event, shortcut) else { return false }
    toggle()
    return true
  }

  private func isRecordingShortcut(in event: NSEvent) -> Bool {
    event.window?.firstResponder is FnShortcutRecorderControl
  }

  private func removeMonitors() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
  }

  static func matches(_ event: NSEvent, _ shortcut: KeyboardShortcut) -> Bool {
    guard let keyCode = shortcut.keyCode else { return false }
    return event.keyCode == keyCode && event.modifierFlags.swiftShiftShortcutFlags == shortcut.modifierFlags
  }
}
