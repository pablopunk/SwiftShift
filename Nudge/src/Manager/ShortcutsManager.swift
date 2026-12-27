import ShortcutRecorder
import CGEventSupervisor
import AppKit

fileprivate let nudgeReplayMarker: Int64 = 0x4E5544474552504C  // "NUDGERPL"
fileprivate let nudgeClickDragThreshold: CGFloat = 4
fileprivate func isNudgeReplay(_ event: CGEvent) -> Bool {
  event.getIntegerValueField(.eventSourceUserData) == nudgeReplayMarker
}
fileprivate func postNudgeReplay(_ event: CGEvent) {
  guard let copy = event.copy() else { return }
  copy.setIntegerValueField(.eventSourceUserData, value: nudgeReplayMarker)
  copy.post(tap: .cghidEventTap)
}

/// Whether the button that produced `event` (a mouse down) is still physically held.
fileprivate func isButtonStillHeld(for event: CGEvent) -> Bool {
  let button: CGMouseButton = event.type == .rightMouseDown ? .right : .left
  return CGEventSource.buttonState(.hidSystemState, button: button)
}

enum ShortcutType: String, CaseIterable {
  case move = "Move"
  case resize = "Resize"
}

enum MouseButton: String, CaseIterable {
  case none = "None"
  case left = "Left"
  case right = "Right"
  case both = "Both"

  static func parse(rawValue: String?) -> MouseButton {
    guard let rawValue = rawValue else { return .none }
    if let value = MouseButton(rawValue: rawValue) {
      return value
    } else {
      return .none
    }
  }
}

extension NSEvent.ModifierFlags {
  static let nudgeShortcutMask: NSEvent.ModifierFlags = [.command, .option, .shift, .control, .function]

  var nudgeShortcutFlags: NSEvent.ModifierFlags {
    intersection(.nudgeShortcutMask)
  }
}

struct KeyboardShortcut: Codable, Equatable {
  var keyCode: UInt16?
  private var modifierFlagsRawValue: UInt
  var characters: String?
  var charactersIgnoringModifiers: String?

  var modifierFlags: NSEvent.ModifierFlags {
    get { NSEvent.ModifierFlags(rawValue: modifierFlagsRawValue).nudgeShortcutFlags }
    set { modifierFlagsRawValue = newValue.nudgeShortcutFlags.rawValue }
  }

  var isModifierOnly: Bool {
    keyCode == nil
  }

  var usesFunctionModifier: Bool {
    modifierFlags.contains(.function)
  }

  var shortcutRecorderShortcut: Shortcut? {
    guard !usesFunctionModifier else { return nil }
    let rawKeyCode = keyCode ?? UInt16.max
    guard let shortcutKeyCode = KeyCode(rawValue: rawKeyCode) else { return nil }

    return Shortcut(
      code: shortcutKeyCode,
      modifierFlags: modifierFlags,
      characters: characters,
      charactersIgnoringModifiers: keyCode == nil ? nil : charactersIgnoringModifiers
    )
  }

  var displayString: String {
    let flags = modifierFlags
    var parts: [String] = []

    if flags.contains(.function) { parts.append("fn") }
    if flags.contains(.control) { parts.append("⌃") }
    if flags.contains(.option) { parts.append("⌥") }
    if flags.contains(.shift) { parts.append("⇧") }
    if flags.contains(.command) { parts.append("⌘") }

    if let keyCode = keyCode {
      parts.append(Self.displayString(forKeyCode: keyCode, charactersIgnoringModifiers: charactersIgnoringModifiers))
    }

    return parts.isEmpty ? "Record Shortcut" : parts.joined()
  }

  init(keyCode: UInt16?, modifierFlags: NSEvent.ModifierFlags, characters: String? = nil, charactersIgnoringModifiers: String? = nil) {
    self.keyCode = keyCode
    self.modifierFlagsRawValue = modifierFlags.nudgeShortcutFlags.rawValue
    self.characters = characters
    self.charactersIgnoringModifiers = charactersIgnoringModifiers
  }

  init(shortcut: Shortcut) {
    let legacyKeyCode = shortcut.keyCode.rawValue
    let isModifierOnly = shortcut.charactersIgnoringModifiers == nil || legacyKeyCode == UInt16.max
    self.init(
      keyCode: isModifierOnly ? nil : legacyKeyCode,
      modifierFlags: shortcut.modifierFlags,
      characters: shortcut.characters,
      charactersIgnoringModifiers: shortcut.charactersIgnoringModifiers
    )
  }

  static func canUseWithoutModifiers(keyCode: UInt16) -> Bool {
    functionKeyCodes.contains(keyCode)
  }

  private static let functionKeyCodes = Set<UInt16>([
    122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
    103, 111, 105, 107, 113, 106, 64, 79, 80, 90
  ])

  private static func displayString(forKeyCode keyCode: UInt16, charactersIgnoringModifiers: String?) -> String {
    if let charactersIgnoringModifiers = charactersIgnoringModifiers, !charactersIgnoringModifiers.isEmpty {
      if charactersIgnoringModifiers == " " {
        return "Space"
      }
      return charactersIgnoringModifiers.uppercased()
    }

    switch keyCode {
    case 36: return "Return"
    case 48: return "Tab"
    case 49: return "Space"
    case 51: return "Delete"
    case 53: return "Esc"
    case 64: return "F17"
    case 79: return "F18"
    case 80: return "F19"
    case 90: return "F20"
    case 96: return "F5"
    case 97: return "F6"
    case 98: return "F7"
    case 99: return "F3"
    case 100: return "F8"
    case 101: return "F9"
    case 103: return "F11"
    case 105: return "F13"
    case 106: return "F16"
    case 107: return "F14"
    case 109: return "F10"
    case 111: return "F12"
    case 113: return "F15"
    case 118: return "F4"
    case 120: return "F2"
    case 122: return "F1"
    case 123: return "Left"
    case 124: return "Right"
    case 125: return "Down"
    case 126: return "Up"
    default: return "<\(keyCode)>"
    }
  }
}

struct UserShortcut {
  var type: ShortcutType
  var shortcut: Shortcut?
  var keyboardShortcut: KeyboardShortcut?
  var mouseButton: MouseButton
  var keyboardEnabled: Bool
  var mouseEnabled: Bool

  init(type: ShortcutType, shortcut: Shortcut? = nil, keyboardShortcut: KeyboardShortcut? = nil, mouseButton: MouseButton, keyboardEnabled: Bool = true, mouseEnabled: Bool = false) {
    self.type = type
    self.shortcut = shortcut
    self.keyboardShortcut = keyboardShortcut ?? shortcut.map { KeyboardShortcut(shortcut: $0) }
    self.mouseButton = mouseButton
    self.keyboardEnabled = keyboardEnabled
    self.mouseEnabled = mouseEnabled
  }
}

extension Notification.Name {
  static let shortcutsDidChange = Notification.Name("shortcutsDidChange")
}

class ShortcutsManager {
  static let shared = ShortcutsManager()
  var globalMonitors: [Any] = []
  private(set) var activeShortcuts: [ShortcutType: Bool] = [:]
  private var mouseSubscriptions: Set<String> = []
  /// Per action: hands back a withheld mouse-down when its subscriptions are torn down mid-press,
  /// so the app under the pointer doesn't lose the click.
  private var pendingPressFlushers: [MouseAction: () -> Void] = [:]
  private var workspaceNotificationObserver: Any?
  private var systemEventObservers: [Any] = []
  var hasActiveShortcut: Bool {
    activeShortcuts.values.contains(true)
  }

  private init() {
    for type in ShortcutType.allCases {
      activeShortcuts[type] = false
    }
    registerForWorkspaceNotifications()
    registerForSystemEventNotifications()
    updateGlobalShortcuts()
  }

  deinit {
    unregisterForWorkspaceNotifications()
    unregisterForSystemEventNotifications()
  }

  private func registerForWorkspaceNotifications() {
    let notificationCenter = NSWorkspace.shared.notificationCenter
    workspaceNotificationObserver = notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification,
      object: nil,
      queue: .main) { [weak self] _ in
        self?.handleSpaceChange()
      }
  }

  private func unregisterForWorkspaceNotifications() {
    if let observer = workspaceNotificationObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      workspaceNotificationObserver = nil
    }
  }

  /// Register for system events that can silently disable the CGEventTap.
  /// macOS kills event taps on sleep/wake, display changes, and session
  /// transitions without notifying the app. We rebuild all input hooks
  /// when these occur — the same effect as restarting the app.
  private func registerForSystemEventNotifications() {
    let nc = NSWorkspace.shared.notificationCenter

    let wakeObserver = nc.addObserver(
      forName: NSWorkspace.didWakeNotification,
      object: nil,
      queue: .main) { [weak self] _ in
        self?.rebuildAllInputHooks()
      }
    systemEventObservers.append(wakeObserver)

    let sessionObserver = nc.addObserver(
      forName: NSWorkspace.sessionDidBecomeActiveNotification,
      object: nil,
      queue: .main) { [weak self] _ in
        self?.rebuildAllInputHooks()
      }
    systemEventObservers.append(sessionObserver)

    let screensObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification,
      object: nil,
      queue: .main) { [weak self] _ in
        self?.rebuildAllInputHooks()
      }
    systemEventObservers.append(screensObserver)
  }

  private func unregisterForSystemEventNotifications() {
    let workspaceCenter = NSWorkspace.shared.notificationCenter
    let defaultCenter = NotificationCenter.default
    for observer in systemEventObservers {
      workspaceCenter.removeObserver(observer)
      defaultCenter.removeObserver(observer)
    }
    systemEventObservers = []
  }

  /// Fully tear down and rebuild all input interception infrastructure.
  /// Call this when the CGEventTap may have been disabled by the system
  /// (sleep, display change, session lock, etc.).
  private func rebuildAllInputHooks() {
    // After a system event we can't trust that modifier keys are still held.
    // Let the next key event re-establish tracking naturally.
    stopAllActiveTracking()
    CGEventSupervisor.shared.cancelAll()
    updateGlobalShortcuts()
    MouseChordActionManager.shared.forceRebuild()
  }

  func applyEnabledState() {
    stopAllActiveTracking()
    updateGlobalShortcuts()
    MouseChordActionManager.shared.updateSubscriptions()
  }

  private func stopAllActiveTracking() {
    for type in ShortcutType.allCases where activeShortcuts[type] == true {
      let action: MouseAction = type == .move ? .move : .resize
      MouseTracker.shared.stopTracking(for: action)
      cleanupMouseSubscriptions(action: action)
      activeShortcuts[type] = false
    }
  }

  private func handleSpaceChange() {
    for type in ShortcutType.allCases where activeShortcuts[type] == true {
      let action: MouseAction = type == .move ? .move : .resize
      if let loaded = load(for: type) {
        stopTracking(loaded, action)
      } else {
        MouseTracker.shared.stopTracking(for: action)
        cleanupMouseSubscriptions(action: action)
        activeShortcuts[type] = false
      }
    }
  }

  func cleanupAllShortcuts() {
    for type in ShortcutType.allCases {
      if activeShortcuts[type] == true {
        let action = type == .move ? MouseAction.move : MouseAction.resize
        MouseTracker.shared.stopTracking(for: action)
        cleanupMouseSubscriptions(action: action)
      }
    }
    removeGlobalMonitors()
    removeAllActions()
    for type in ShortcutType.allCases {
      activeShortcuts[type] = false
    }
    unregisterForWorkspaceNotifications()
  }

  func save(_ userShortcut: UserShortcut) {
    if let keyboardShortcut = userShortcut.keyboardShortcut {
      do {
        let data = try JSONEncoder().encode(keyboardShortcut)
        UserDefaults.standard.set(data, forKey: keyboardShortcutKey(for: userShortcut.type))

        if let shortcut = userShortcut.shortcut ?? keyboardShortcut.shortcutRecorderShortcut {
          let data = try NSKeyedArchiver.archivedData(withRootObject: shortcut, requiringSecureCoding: false)
          UserDefaults.standard.set(data, forKey: userShortcut.type.rawValue)
        } else {
          UserDefaults.standard.removeObject(forKey: userShortcut.type.rawValue)
        }
      } catch {
        print("Error: \(error)")
      }
    } else {
      UserDefaults.standard.removeObject(forKey: keyboardShortcutKey(for: userShortcut.type))
      UserDefaults.standard.removeObject(forKey: userShortcut.type.rawValue)
    }

    UserDefaults.standard.set(userShortcut.mouseButton.rawValue, forKey: mouseButtonKey(for: userShortcut.type))
    UserDefaults.standard.set(userShortcut.keyboardEnabled, forKey: keyboardEnabledKey(for: userShortcut.type))
    UserDefaults.standard.set(userShortcut.mouseEnabled, forKey: mouseEnabledKey(for: userShortcut.type))

    updateGlobalShortcuts()
    MouseChordActionManager.shared.updateSubscriptions()
    NotificationCenter.default.post(name: .shortcutsDidChange, object: userShortcut.type)
  }

  func load(for type: ShortcutType) -> UserShortcut? {
    let mouseButton = MouseButton.parse(rawValue: UserDefaults.standard.string(forKey: mouseButtonKey(for: type)))
    let hasSavedKeyboardTrigger = UserDefaults.standard.object(forKey: keyboardEnabledKey(for: type)) != nil
    let hasSavedMouseTrigger = UserDefaults.standard.object(forKey: mouseEnabledKey(for: type)) != nil
    let keyboardEnabled = loadTriggerBool(forKey: keyboardEnabledKey(for: type), defaultValue: true)
    let mouseEnabled = loadTriggerBool(
      forKey: mouseEnabledKey(for: type),
      defaultValue: !hasSavedKeyboardTrigger && !hasSavedMouseTrigger && PreferencesManager.loadBool(for: .requireMouseClick) && mouseButton != .none
    )

    if let data = UserDefaults.standard.data(forKey: keyboardShortcutKey(for: type)) {
      do {
        let keyboardShortcut = try JSONDecoder().decode(KeyboardShortcut.self, from: data)
        let shortcut = loadLegacyShortcut(for: type) ?? keyboardShortcut.shortcutRecorderShortcut
        return UserShortcut(type: type, shortcut: shortcut, keyboardShortcut: keyboardShortcut, mouseButton: mouseButton, keyboardEnabled: keyboardEnabled, mouseEnabled: mouseEnabled)
      } catch {
        print("Error decoding shortcut: \(error.localizedDescription)")
      }
    }

    if let shortcut = loadLegacyShortcut(for: type) {
      let migrated = UserShortcut(type: type, shortcut: shortcut, mouseButton: mouseButton, keyboardEnabled: keyboardEnabled, mouseEnabled: mouseEnabled)

      if let keyboardShortcut = migrated.keyboardShortcut {
        do {
          let data = try JSONEncoder().encode(keyboardShortcut)
          UserDefaults.standard.set(data, forKey: keyboardShortcutKey(for: type))
          UserDefaults.standard.set(mouseButton.rawValue, forKey: mouseButtonKey(for: type))
        } catch {
          print("Error migrating shortcut: \(error.localizedDescription)")
        }
      }

      return migrated
    }

    return UserShortcut(type: type, mouseButton: mouseButton, keyboardEnabled: keyboardEnabled, mouseEnabled: mouseEnabled)
  }

  func delete(for type: ShortcutType) {
    UserDefaults.standard.removeObject(forKey: keyboardShortcutKey(for: type))
    UserDefaults.standard.removeObject(forKey: type.rawValue)
    UserDefaults.standard.removeObject(forKey: mouseButtonKey(for: type))
    UserDefaults.standard.removeObject(forKey: keyboardEnabledKey(for: type))
    UserDefaults.standard.removeObject(forKey: mouseEnabledKey(for: type))
    updateGlobalShortcuts()
    MouseChordActionManager.shared.updateSubscriptions()
    NotificationCenter.default.post(name: .shortcutsDidChange, object: type)
  }

  func removeClickActionsForAll() {
    for type in ShortcutType.allCases {
      if var userShortcut = load(for: type) {
        userShortcut.mouseButton = .none
        userShortcut.mouseEnabled = false
        self.save(userShortcut)
      }
    }
  }

  private func clearActionsAndMonitors() {
    removeAllActions()
    removeGlobalMonitors()
    cleanupAllMouseSubscriptions()
  }

  private func removeAllActions() {
    AppDelegate.shared.shortcutMonitor?.removeAllActions()
  }

  private func removeGlobalMonitors() {
    for monitor in self.globalMonitors {
      NSEvent.removeMonitor(monitor)
    }
    self.globalMonitors = []
  }

  private func cleanupAllMouseSubscriptions() {
    let flushers = pendingPressFlushers
    pendingPressFlushers = [:]
    flushers.values.forEach { $0() }
    for subscriptionKey in mouseSubscriptions {
      CGEventSupervisor.shared.cancel(subscriber: subscriptionKey)
    }
    mouseSubscriptions.removeAll()
  }

  private func keyboardShortcutKey(for type: ShortcutType) -> String {
    "\(type.rawValue)_keyboardShortcut"
  }

  private func mouseButtonKey(for type: ShortcutType) -> String {
    "\(type.rawValue)_mouseButton"
  }

  private func keyboardEnabledKey(for type: ShortcutType) -> String {
    "\(type.rawValue)_keyboardEnabled"
  }

  private func mouseEnabledKey(for type: ShortcutType) -> String {
    "\(type.rawValue)_mouseEnabled"
  }

  private func loadTriggerBool(forKey key: String, defaultValue: Bool) -> Bool {
    guard UserDefaults.standard.object(forKey: key) != nil else { return defaultValue }
    return UserDefaults.standard.bool(forKey: key)
  }

  private func loadLegacyShortcut(for type: ShortcutType) -> Shortcut? {
    guard let data = UserDefaults.standard.data(forKey: type.rawValue) else { return nil }
    do {
      return try NSKeyedUnarchiver.unarchivedObject(ofClass: Shortcut.self, from: data)
    } catch {
      print("Error unarchiving data: \(error.localizedDescription)")
      return nil
    }
  }

  // Regular shortcuts (key + modifiers)
  private func addActions(mouseAction: MouseAction, for userShortcut: UserShortcut) {
    guard let shortcut = userShortcut.shortcut else { return }

    let keydownAction = ShortcutAction(shortcut: shortcut) { _ in
      self.activeShortcuts[userShortcut.type] = true
      self.startTracking(userShortcut, mouseAction)
      return true
    }

    let keyupAction = ShortcutAction(shortcut: shortcut) { _ in
      self.stopTracking(userShortcut, mouseAction)
      self.activeShortcuts[userShortcut.type] = false
      return true
    }

    AppDelegate.shared.shortcutMonitor?.addAction(keydownAction, forKeyEvent: .down)
    AppDelegate.shared.shortcutMonitor?.addAction(keyupAction, forKeyEvent: .up)
  }

  // Handle modifier-only shortcuts
  private func addGlobalMonitors(mouseAction: MouseAction, for userShortcut: UserShortcut) {
    guard let shortcut = userShortcut.shortcut else { return }

    let flagsChangedHandler: (NSEvent) -> Void = { [weak self] event in
      guard let self = self else { return }

      let eventFlags = event.modifierFlags.nudgeShortcutFlags
      let shortcutFlags = shortcut.modifierFlags.nudgeShortcutFlags
      let shortcutType = userShortcut.type
      let isActive = self.activeShortcuts[shortcutType] ?? false
      let keysDown = self.checkForAdditionalKeysDown()

      if eventFlags == shortcutFlags && !isActive && !keysDown {
        self.startTracking(userShortcut, mouseAction)
        self.activeShortcuts[shortcutType] = true
      } else if eventFlags != shortcutFlags && isActive {
        self.stopTracking(userShortcut, mouseAction)
        self.activeShortcuts[shortcutType] = false
      }
    }

    if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged], handler: flagsChangedHandler) {
      globalMonitors.append(monitor)
    }

    // Monitor key events to release shortcut when non-modifier keys are pressed
    if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp], handler: { [weak self] event in
      guard let self = self else { return }

      for type in ShortcutType.allCases {
        if self.activeShortcuts[type] == true {
          let action = type == .move ? MouseAction.move : MouseAction.resize
          if let loaded = self.load(for: type) {
            self.stopTracking(loaded, action)
          } else {
            MouseTracker.shared.stopTracking(for: action)
          }
          self.activeShortcuts[type] = false
        }
      }
    }) {
      globalMonitors.append(monitor)
    }

    if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged], handler: { event in
      flagsChangedHandler(event)
      return event
    }) {
      globalMonitors.append(monitor)
    }
  }

  private func addEventMonitors(mouseAction: MouseAction, for userShortcut: UserShortcut) {
    guard userShortcut.keyboardShortcut != nil else { return }

    let eventHandler: (NSEvent) -> Void = { [weak self] event in
      self?.handleShortcutEvent(event, mouseAction: mouseAction, for: userShortcut)
    }

    if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp], handler: eventHandler) {
      globalMonitors.append(monitor)
    }

    if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp], handler: { event in
      eventHandler(event)
      return event
    }) {
      globalMonitors.append(monitor)
    }
  }

  private func handleShortcutEvent(_ event: NSEvent, mouseAction: MouseAction, for userShortcut: UserShortcut) {
    guard let keyboardShortcut = userShortcut.keyboardShortcut else { return }

    let shortcutType = userShortcut.type
    let isActive = activeShortcuts[shortcutType] ?? false

    switch event.type {
    case .flagsChanged:
      if keyboardShortcut.isModifierOnly {
        let isMatching = event.modifierFlags.nudgeShortcutFlags == keyboardShortcut.modifierFlags
        if isMatching && !isActive {
          startTracking(userShortcut, mouseAction)
          activeShortcuts[shortcutType] = true
        } else if !isMatching && isActive {
          stopTracking(userShortcut, mouseAction)
        }
      } else if isActive && event.modifierFlags.nudgeShortcutFlags != keyboardShortcut.modifierFlags {
        stopTracking(userShortcut, mouseAction)
      }
    case .keyDown:
      guard !event.isARepeat else { return }

      if keyboardShortcut.isModifierOnly {
        if isActive {
          stopTracking(userShortcut, mouseAction)
        }
      } else if matches(event, keyboardShortcut) {
        if !isActive {
          activeShortcuts[shortcutType] = true
          startTracking(userShortcut, mouseAction)
        }
      } else if isActive {
        stopTracking(userShortcut, mouseAction)
      }
    case .keyUp:
      if keyboardShortcut.isModifierOnly {
        if isActive {
          stopTracking(userShortcut, mouseAction)
        }
      } else if event.keyCode == keyboardShortcut.keyCode && isActive {
        stopTracking(userShortcut, mouseAction)
      }
    default:
      break
    }
  }

  private func matches(_ event: NSEvent, _ shortcut: KeyboardShortcut) -> Bool {
    guard let keyCode = shortcut.keyCode else { return false }
    return event.keyCode == keyCode && event.modifierFlags.nudgeShortcutFlags == shortcut.modifierFlags
  }

  private func checkForAdditionalKeysDown() -> Bool {
    guard let currentEvent = NSApp.currentEvent else { return false }
    switch currentEvent.type {
    case .keyDown, .keyUp:
      let nonModifierKeyCodes = Set<UInt16>(36...126)
      if nonModifierKeyCodes.contains(currentEvent.keyCode) {
        return true
      }
    default:
      break
    }
    return false
  }

  private func updateGlobalShortcuts() {
    clearActionsAndMonitors()
    guard PreferencesManager.isNudgeEnabled else { return }

    for type in ShortcutType.allCases {
      if let userShortcut = load(for: type), userShortcut.keyboardEnabled, let keyboardShortcut = userShortcut.keyboardShortcut {
        let mouseAction = type == .move ? MouseAction.move : MouseAction.resize

        if keyboardShortcut.usesFunctionModifier || userShortcut.shortcut == nil {
          addEventMonitors(mouseAction: mouseAction, for: userShortcut)
        } else if let shortcut = userShortcut.shortcut {
          let isModifierOnlyShortcut = keyboardShortcut.isModifierOnly || shortcut.charactersIgnoringModifiers == nil

          if isModifierOnlyShortcut {
            addGlobalMonitors(mouseAction: mouseAction, for: userShortcut)
          } else {
            addActions(mouseAction: mouseAction, for: userShortcut)
          }
        } else {
          addEventMonitors(mouseAction: mouseAction, for: userShortcut)
        }
      }
    }
  }

  private func startTracking(_ userShortcut: UserShortcut, _ action: MouseAction) {
    if !userShortcut.mouseEnabled || userShortcut.mouseButton == .none {
      MouseTracker.shared.startTracking(for: action, button: .none)
      return
    }

    if userShortcut.mouseButton == .both {
      startTrackingWithBothMouseButtons(userShortcut, action)
      return
    }

    let downEvent: CGEventType = userShortcut.mouseButton == .left ? .leftMouseDown : .rightMouseDown
    let dragEvent: CGEventType = userShortcut.mouseButton == .left ? .leftMouseDragged : .rightMouseDragged
    let upEvent: CGEventType = userShortcut.mouseButton == .left ? .leftMouseUp : .rightMouseUp
    let downKey = "\(action.rawValue)_mouseDown"
    let dragKey = "\(action.rawValue)_mouseDrag"
    let upKey = "\(action.rawValue)_mouseUp"
    var pendingDown: CGEvent?
    var pendingLocation: CGPoint = .zero
    var didStartTracking = false

    // Be defensive: shortcut events can arrive repeatedly or cleanup can be skipped
    // by system state changes. Ensure we never accumulate duplicate event taps.
    cleanupMouseSubscriptions(action: action)

    CGEventSupervisor.shared.subscribe(
      as: downKey,
      to: .cgEvents(downEvent),
      using: { [weak self] event in
        guard let self = self, self.activeShortcuts[userShortcut.type] == true else { return }
        if isNudgeReplay(event) { return }
        guard self.isShortcutStillPressed(userShortcut) else {
          self.stopTracking(userShortcut, action)
          return
        }
        if WindowManager.isIgnoredApp(at: event.location) { return }
        pendingDown = event.copy()
        pendingLocation = event.location
        didStartTracking = false
        event.cancel()
      })

    CGEventSupervisor.shared.subscribe(
      as: dragKey,
      to: .cgEvents(dragEvent),
      using: { [weak self] event in
        guard let self = self, self.activeShortcuts[userShortcut.type] == true else { return }
        if isNudgeReplay(event) { return }
        guard self.isShortcutStillPressed(userShortcut) else { return }
        guard pendingDown != nil, !didStartTracking else { return }
        let dx = event.location.x - pendingLocation.x
        let dy = event.location.y - pendingLocation.y
        guard hypot(dx, dy) > nudgeClickDragThreshold else { return }
        MouseTracker.shared.startTracking(for: action, button: userShortcut.mouseButton)
        if MouseTracker.shared.isActivelyTracking(for: action) {
          didStartTracking = true
        } else if let pending = pendingDown {
          postNudgeReplay(pending)
          pendingDown = nil
        }
      })

    CGEventSupervisor.shared.subscribe(
      as: upKey,
      to: .cgEvents(upEvent),
      using: { [weak self] event in
        guard let self = self, self.activeShortcuts[userShortcut.type] == true else { return }
        if isNudgeReplay(event) { return }
        guard self.isShortcutStillPressed(userShortcut) else {
          // Modifiers went up before the button: finish the press instead of leaking a bare mouse-up.
          if let pending = pendingDown {
            pendingDown = nil
            event.cancel()
            if !didStartTracking {
              postNudgeReplay(pending)
              postNudgeReplay(event)
            }
          }
          self.stopTracking(userShortcut, action)
          return
        }
        guard let pending = pendingDown else { return }
        pendingDown = nil
        event.cancel()
        if didStartTracking {
          didStartTracking = false
          MouseTracker.shared.stopTracking(for: action)
        } else {
          postNudgeReplay(pending)
          postNudgeReplay(event)
        }
      })

    mouseSubscriptions.insert(downKey)
    mouseSubscriptions.insert(dragKey)
    mouseSubscriptions.insert(upKey)
    pendingPressFlushers[action] = {
      // Torn down while the button is still held and no gesture started: hand the press back.
      // Its real mouse-up then reaches the app normally, since nothing intercepts it anymore.
      if let pending = pendingDown, !didStartTracking, isButtonStillHeld(for: pending) {
        postNudgeReplay(pending)
      }
      pendingDown = nil
    }
  }

  private func startTrackingWithBothMouseButtons(_ userShortcut: UserShortcut, _ action: MouseAction) {
    let downKey = "\(action.rawValue)_mouseDown"
    let upKey = "\(action.rawValue)_mouseUp"
    var leftButtonIsDown = false
    var rightButtonIsDown = false
    var leftDownEvent: CGEvent?
    var rightDownEvent: CGEvent?
    var isMouseTracking = false

    cleanupMouseSubscriptions(action: action)

    CGEventSupervisor.shared.subscribe(
      as: downKey,
      to: .cgEvents(.leftMouseDown, .rightMouseDown),
      using: { [weak self] event in
        guard let self = self, self.activeShortcuts[userShortcut.type] == true else { return }
        if isNudgeReplay(event) { return }
        guard self.isShortcutStillPressed(userShortcut) else {
          self.stopTracking(userShortcut, action)
          return
        }

        if WindowManager.isIgnoredApp(at: event.location) { return }

        if event.type == .leftMouseDown {
          leftButtonIsDown = true
          leftDownEvent = event.copy()
        } else if event.type == .rightMouseDown {
          rightButtonIsDown = true
          rightDownEvent = event.copy()
        }

        event.cancel()

        if leftButtonIsDown && rightButtonIsDown && !isMouseTracking {
          isMouseTracking = true
          // Both presses now belong to the gesture: neither may be replayed as a click later.
          leftDownEvent = nil
          rightDownEvent = nil
          MouseTracker.shared.startTracking(for: action, button: .both)
        }
      })

    CGEventSupervisor.shared.subscribe(
      as: upKey,
      to: .cgEvents(.leftMouseUp, .rightMouseUp),
      using: { [weak self] event in
        guard let self = self, self.activeShortcuts[userShortcut.type] == true else { return }
        if isNudgeReplay(event) { return }
        guard self.isShortcutStillPressed(userShortcut) else {
          // Modifiers went up before this button: swallow its up, or finish a plain click.
          let pending: CGEvent? = event.type == .leftMouseUp ? leftDownEvent : rightDownEvent
          let intercepted = (event.type == .leftMouseUp && leftButtonIsDown) || (event.type == .rightMouseUp && rightButtonIsDown)
          if event.type == .leftMouseUp { leftButtonIsDown = false; leftDownEvent = nil } else { rightButtonIsDown = false; rightDownEvent = nil }
          if intercepted {
            event.cancel()
            if let pending, !isMouseTracking {
              postNudgeReplay(pending)
              postNudgeReplay(event)
            }
          }
          self.stopTracking(userShortcut, action)
          return
        }

        let wasIntercepted = (event.type == .leftMouseUp && leftButtonIsDown) || (event.type == .rightMouseUp && rightButtonIsDown)
        guard wasIntercepted else { return }

        let pendingDown: CGEvent? = event.type == .leftMouseUp ? leftDownEvent : rightDownEvent
        if event.type == .leftMouseUp {
          leftButtonIsDown = false
          leftDownEvent = nil
        } else if event.type == .rightMouseUp {
          rightButtonIsDown = false
          rightDownEvent = nil
        }

        event.cancel()

        if isMouseTracking {
          MouseTracker.shared.stopTracking(for: action)
          isMouseTracking = false
        } else if let pending = pendingDown {
          postNudgeReplay(pending)
          postNudgeReplay(event)
        }
      })

    mouseSubscriptions.insert(downKey)
    mouseSubscriptions.insert(upKey)
    pendingPressFlushers[action] = {
      if !isMouseTracking {
        for pending in [leftDownEvent, rightDownEvent].compactMap({ $0 }) where isButtonStillHeld(for: pending) {
          postNudgeReplay(pending)
        }
      }
      leftDownEvent = nil
      rightDownEvent = nil
    }
  }

  private func stopTracking(_ userShortcut: UserShortcut, _ action: MouseAction) {
    MouseTracker.shared.stopTracking(for: action)
    cleanupMouseSubscriptions(action: action)
    activeShortcuts[userShortcut.type] = false
  }

  private func isShortcutStillPressed(_ userShortcut: UserShortcut) -> Bool {
    guard let keyboardShortcut = userShortcut.keyboardShortcut else { return false }
    return NSEvent.modifierFlags.nudgeShortcutFlags == keyboardShortcut.modifierFlags
  }

  private func cleanupMouseSubscriptions(action: MouseAction) {
    pendingPressFlushers.removeValue(forKey: action)?()
    let downKey = "\(action.rawValue)_mouseDown"
    let dragKey = "\(action.rawValue)_mouseDrag"
    let upKey = "\(action.rawValue)_mouseUp"

    CGEventSupervisor.shared.cancel(subscriber: downKey)
    CGEventSupervisor.shared.cancel(subscriber: dragKey)
    CGEventSupervisor.shared.cancel(subscriber: upKey)

    mouseSubscriptions.remove(downKey)
    mouseSubscriptions.remove(dragKey)
    mouseSubscriptions.remove(upKey)
  }
}

class MouseChordActionManager {
  static let shared = MouseChordActionManager()

  private struct PendingMouseDown {
    let event: CGEvent
  }

  private let subscriberKey = "mouseOnlyBothButtonsChord"
  private var replayedMouseEventMarker: Int64 { nudgeReplayMarker }
  private var isSubscribed = false
  private var activeAction: MouseAction?
  private var cachedMouseOnlyAction: MouseAction?
  private var isChordSuppressed = false
  private var isPassingThroughMouseGesture = false
  private var pendingInitialMouseDown: PendingMouseDown?
  private var leftButtonIsDown = false
  private var rightButtonIsDown = false
  private var workspaceNotificationObserver: Any?
  private var healthCheckTimer: Timer?

  private init() {
    registerForWorkspaceNotifications()
    startHealthCheckTimer()
  }

  deinit {
    cleanup()
  }

  func updateSubscriptions() {
    cachedMouseOnlyAction = configuredMouseOnlyAction()

    if cachedMouseOnlyAction != nil {
      subscribeIfNeeded()
    } else {
      stopChordAction(resetButtons: true)
      unsubscribe()
    }
  }

  /// Force teardown and rebuild of mouse-only chord subscriptions.
  /// Use after system events (sleep, display change, session lock)
  /// that may have disabled the CGEventTap without our knowledge.
  func forceRebuild() {
    stopChordAction(resetButtons: true)
    unsubscribe()
    cachedMouseOnlyAction = nil
    updateSubscriptions()
  }

  /// Periodic health check for the CGEventTap. macOS can silently disable
  /// taps during Secure Input sessions (password prompts, sudo in Terminal)
  /// with no notification. This timer ensures we recover within 60 seconds.
  private func startHealthCheckTimer() {
    healthCheckTimer?.invalidate()
    healthCheckTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      guard let self = self, self.isSubscribed else { return }
      // Don't rebuild mid-gesture — would drop pending mouse events
      // activeAction is set during an active chord drag;
      // pendingInitialMouseDown is set between the first and second button press
      guard self.activeAction == nil, self.pendingInitialMouseDown == nil else { return }
      self.forceRebuild()
    }
  }

  func cleanup() {
    healthCheckTimer?.invalidate()
    healthCheckTimer = nil
    stopChordAction(resetButtons: true)
    unsubscribe()
    unregisterForWorkspaceNotifications()
  }

  private func registerForWorkspaceNotifications() {
    let notificationCenter = NSWorkspace.shared.notificationCenter
    workspaceNotificationObserver = notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification,
      object: nil,
      queue: .main) { [weak self] _ in
        self?.stopChordAction(resetButtons: true)
      }
  }

  private func unregisterForWorkspaceNotifications() {
    if let observer = workspaceNotificationObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      workspaceNotificationObserver = nil
    }
  }

  private func subscribeIfNeeded() {
    guard !isSubscribed else {
      return
    }

    CGEventSupervisor.shared.subscribe(
      as: subscriberKey,
      to: .cgEvents(.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .leftMouseDragged, .rightMouseDragged),
      using: { [weak self] event in
        self?.handle(event)
      })

    isSubscribed = true
  }

  private func unsubscribe() {
    guard isSubscribed else {
      return
    }
    CGEventSupervisor.shared.cancel(subscriber: subscriberKey)
    isSubscribed = false
  }

  private func handle(_ event: CGEvent) {
    guard !isReplayedMouseEvent(event) else {
      return
    }

    syncButtonStateFromSystem()

    guard cachedMouseOnlyAction != nil else {
      stopChordAction(resetButtons: true)
      unsubscribe()
      return
    }

    switch event.type {
    case .leftMouseDown:
      leftButtonIsDown = true
      handleButtonDown(event)
    case .rightMouseDown:
      rightButtonIsDown = true
      handleButtonDown(event)
    case .leftMouseUp:
      leftButtonIsDown = false
      handleButtonUp(event)
    case .rightMouseUp:
      rightButtonIsDown = false
      handleButtonUp(event)
    case .leftMouseDragged, .rightMouseDragged:
      handleDrag(event)
    default:
      break
    }

    recoverIfGestureEnded()
  }

  private func handleButtonDown(_ event: CGEvent) {
    if activeAction != nil || isChordSuppressed {
      event.cancel()
      return
    }

    if isPassingThroughMouseGesture {
      return
    }

    if ShortcutsManager.shared.hasActiveShortcut { return }

    if pendingInitialMouseDown == nil, WindowManager.isIgnoredApp(at: event.location) {
      isPassingThroughMouseGesture = true
      return
    }

    guard pendingInitialMouseDown != nil else {
      if capturePendingInitialMouseDown(event) {
        event.cancel()
      }
      return
    }

    if startChordActionIfReady(eventToCancelOnSuccess: event) {
      pendingInitialMouseDown = nil
      return
    }

    replayPendingInitialMouseDown()
    isPassingThroughMouseGesture = true
  }

  private func handleButtonUp(_ event: CGEvent) {
    if activeAction != nil || isChordSuppressed {
      event.cancel()
      stopActiveChordAction()
      clearSuppressionIfChordEnded()
      return
    }

    if pendingInitialMouseDown != nil {
      replayPendingInitialMouseDown()
      replayMouseEvent(event)
      event.cancel()
      clearPassThroughIfGestureEnded()
      return
    }

    if isPassingThroughMouseGesture {
      clearPassThroughIfGestureEnded()
    }
  }

  private func handleDrag(_ event: CGEvent) {
    if activeAction != nil || isChordSuppressed {
      if leftButtonIsDown && rightButtonIsDown && !ShortcutsManager.shared.hasActiveShortcut, activeAction != nil {
        MouseTracker.shared.queueExternalMouseUpdate(withMouseLocation: event.location, timestamp: ProcessInfo.processInfo.systemUptime)
      } else {
        stopActiveChordAction()
        clearSuppressionIfChordEnded()
      }

      event.cancel()
      return
    }

    if isPassingThroughMouseGesture {
      return
    }

    if pendingInitialMouseDown != nil {
      if startChordActionIfReady(eventToCancelOnSuccess: event) {
        pendingInitialMouseDown = nil
        return
      }

      replayPendingInitialMouseDown()
      replayMouseEvent(event)
      event.cancel()
      isPassingThroughMouseGesture = true
      return
    }

    _ = startChordActionIfReady(eventToCancelOnSuccess: event)
  }

  @discardableResult
  private func startChordActionIfReady(eventToCancelOnSuccess event: CGEvent) -> Bool {
    guard leftButtonIsDown && rightButtonIsDown else {
      return false
    }

    guard !ShortcutsManager.shared.hasActiveShortcut, let action = cachedMouseOnlyAction else {
      return false
    }

    let initialMouseLocation = pendingInitialMouseDown?.event.location ?? event.location

    if MouseTracker.shared.startTrackingForExternalMouseUpdates(for: action, initialMouseLocation: initialMouseLocation) {
      activeAction = action
      isChordSuppressed = true
      event.cancel()
      return true
    }

    return false
  }

  private func capturePendingInitialMouseDown(_ event: CGEvent) -> Bool {
    guard let copiedEvent = event.copy() else {
      return false
    }

    pendingInitialMouseDown = PendingMouseDown(event: copiedEvent)
    return true
  }

  private func replayPendingInitialMouseDown() {
    guard let pendingInitialMouseDown else {
      return
    }

    replayMouseEvent(pendingInitialMouseDown.event)
    self.pendingInitialMouseDown = nil
  }

  private func replayMouseEvent(_ event: CGEvent) {
    guard let copiedEvent = event.copy() else {
      return
    }

    copiedEvent.setIntegerValueField(.eventSourceUserData, value: replayedMouseEventMarker)
    copiedEvent.post(tap: .cghidEventTap)
  }

  private func isReplayedMouseEvent(_ event: CGEvent) -> Bool {
    event.getIntegerValueField(.eventSourceUserData) == replayedMouseEventMarker
  }

  private func stopChordAction(resetButtons: Bool) {
    stopActiveChordAction()
    pendingInitialMouseDown = nil
    isPassingThroughMouseGesture = false

    if resetButtons {
      leftButtonIsDown = false
      rightButtonIsDown = false
      isChordSuppressed = false
    } else {
      clearSuppressionIfChordEnded()
    }
  }

  private func stopActiveChordAction() {
    if let activeAction {
      MouseTracker.shared.stopTracking(for: activeAction)
      self.activeAction = nil
    }
  }

  private func clearSuppressionIfChordEnded() {
    if !leftButtonIsDown && !rightButtonIsDown {
      isChordSuppressed = false
    }
  }

  private func clearPassThroughIfGestureEnded() {
    if !leftButtonIsDown && !rightButtonIsDown {
      isPassingThroughMouseGesture = false
    }
  }

  private func syncButtonStateFromSystem() {
    let leftIsPressed = CGEventSource.buttonState(.hidSystemState, button: .left)
    let rightIsPressed = CGEventSource.buttonState(.hidSystemState, button: .right)
    leftButtonIsDown = leftIsPressed
    rightButtonIsDown = rightIsPressed
  }

  private func recoverIfGestureEnded() {
    syncButtonStateFromSystem()

    if !leftButtonIsDown && !rightButtonIsDown {
      stopChordAction(resetButtons: true)
    }
  }

  private func configuredMouseOnlyAction() -> MouseAction? {
    guard PreferencesManager.isNudgeEnabled else { return nil }

    for type in ShortcutType.allCases {
      guard let shortcut = ShortcutsManager.shared.load(for: type), !shortcut.keyboardEnabled, shortcut.mouseEnabled else {
        continue
      }
      return type == .move ? .move : .resize
    }

    return nil
  }
}
