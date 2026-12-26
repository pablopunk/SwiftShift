import AppKit

// Private window-server API. With `SetsCursorInBackground` on, `NSCursor.set()` changes
// the system cursor even though SwiftShift is a background (LSUIElement) app.
// No public API does this.
private typealias CGSConnectionID = Int32
@_silgen_name("_CGSDefaultConnection")
private func _CGSDefaultConnection() -> CGSConnectionID
@_silgen_name("CGSSetConnectionProperty")
@discardableResult
private func CGSSetConnectionProperty(_ cid: CGSConnectionID, _ target: CGSConnectionID, _ key: CFString, _ value: CFTypeRef) -> Int32

enum CursorState: Equatable {
  case idle
  /// Prefix held, ready to drag.
  case grab
  /// Window is being moved.
  case grabbing
  /// Window is being resized. `nil` quadrant means the bottom-right corner moves.
  case resize(Quadrant?)
}

/// What the prefix observer has seen from the keyboard and left mouse button.
struct GestureObserverState: Equatable {
  var prefixHeld = false
  var leftDragging = false

  var cursorState: CursorState {
    if leftDragging { return .grabbing }
    if prefixHeld { return .grab }
    return .idle
  }

  mutating func flagsChanged(prefixHeld held: Bool) {
    prefixHeld = held
  }

  /// A left click with the prefix held starts the native drag; without the prefix it's a normal click.
  mutating func leftMouseDown() {
    leftDragging = prefixHeld
  }

  mutating func leftMouseUp() {
    leftDragging = false
  }

  /// A key pressed alongside the prefix means a keyboard shortcut (e.g. ⌃⌘Space), not a drag.
  mutating func keyDown() {
    if !leftDragging { prefixHeld = false }
  }
}

/// Shows stock macOS cursors during window gestures:
/// open hand while the native drag prefix is held, closed hand while dragging,
/// and the frame-resize cursor while SwiftShift resizes.
final class CursorManager {
  static let shared = CursorManager()

  /// macOS's built-in "drag any window with ⌃⌘ + click" gesture (`defaults write -g NSWindowShouldDragOnGesture -bool true`).
  static let nativeDragPrefix: NSEvent.ModifierFlags = [.control, .command]
  private static let nativeDragDefaultsKey = "NSWindowShouldDragOnGesture"
  private static let reassertInterval: TimeInterval = 0.05

  private var observer = GestureObserverState()
  private var trackingState: CursorState?
  private(set) var currentState: CursorState = .idle
  private var baseMonitors: [Any] = []
  private var activeMonitors: [Any] = []
  private var reassertTimer: Timer?
  private var enabledObserver: Any?
  private lazy var backgroundCursorEnabled: Bool = {
    let cid = _CGSDefaultConnection()
    return CGSSetConnectionProperty(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
  }()

  private init() {
    installBaseMonitors()
    enabledObserver = NotificationCenter.default.addObserver(forName: .swiftShiftEnabledDidChange, object: nil, queue: .main) { [weak self] _ in
      self?.reset()
    }
  }

  // MARK: - Static helpers (pure, unit-tested)

  static func resolve(observer: CursorState, tracking: CursorState?) -> CursorState {
    tracking ?? observer
  }

  static func isNativeDragPrefix(_ flags: NSEvent.ModifierFlags) -> Bool {
    flags.swiftShiftShortcutFlags == nativeDragPrefix
  }

  @available(macOS 15.0, *)
  static func frameResizePosition(for quadrant: Quadrant?) -> NSCursor.FrameResizePosition {
    switch quadrant {
    case .topLeft: return .topLeft
    case .top: return .top
    case .topRight: return .topRight
    case .left: return .left
    case .right: return .right
    case .bottomLeft: return .bottomLeft
    case .bottom: return .bottom
    case .bottomRight, .center, .none: return .bottomRight
    }
  }

  // MARK: - Hooks for MouseTracker / app lifecycle

  /// A SwiftShift move/resize started. It takes priority over the prefix observer.
  func beginTracking(_ action: MouseAction, quadrant: Quadrant?) {
    switch action {
    case .move: trackingState = .grabbing
    case .resize: trackingState = .resize(quadrant)
    case .none: trackingState = nil
    }
    apply()
  }

  /// The SwiftShift gesture ended. Hand back to the prefix observer (open hand if the prefix is still held).
  func endTracking() {
    trackingState = nil
    observer.leftMouseUp()
    observer.flagsChanged(prefixHeld: shouldObservePrefix(NSEvent.modifierFlags))
    apply()
  }

  /// Re-applies the cursor: the app under the pointer resets it on its own mouse/cursor-rect updates.
  func reassert() {
    guard currentState != .idle else { return }
    cursor(for: currentState).set()
  }

  func reset() {
    observer = GestureObserverState()
    trackingState = nil
    apply()
  }

  func cleanup() {
    reset()
    (baseMonitors + activeMonitors).forEach(NSEvent.removeMonitor)
    baseMonitors = []
    activeMonitors = []
    if let enabledObserver { NotificationCenter.default.removeObserver(enabledObserver) }
    enabledObserver = nil
  }

  // MARK: - Prefix observer (listen-only, never cancels events)

  private func installBaseMonitors() {
    let mask: NSEvent.EventTypeMask = [.flagsChanged, .leftMouseDown, .leftMouseUp, .keyDown]
    if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.handle($0) }) {
      baseMonitors.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] in self?.handle($0); return $0 }) {
      baseMonitors.append(m)
    }
  }

  private func handle(_ event: NSEvent) {
    switch event.type {
    case .flagsChanged:
      observer.flagsChanged(prefixHeld: shouldObservePrefix(event.modifierFlags))
    case .leftMouseDown:
      // Re-check: the pointer may have moved onto an ignored app since the prefix went down.
      observer.flagsChanged(prefixHeld: shouldObservePrefix(event.modifierFlags))
      observer.leftMouseDown()
    case .leftMouseUp:
      observer.leftMouseUp()
      observer.flagsChanged(prefixHeld: shouldObservePrefix(NSEvent.modifierFlags))
    case .keyDown:
      observer.keyDown()
    default:
      return
    }
    apply()
  }

  private func shouldObservePrefix(_ flags: NSEvent.ModifierFlags) -> Bool {
    guard Self.isNativeDragPrefix(flags),
          PreferencesManager.isSwiftShiftEnabled,
          UserDefaults.standard.bool(forKey: Self.nativeDragDefaultsKey) else { return false }
    let location = CGEvent(source: nil)?.location ?? .zero
    return !WindowManager.isIgnoredApp(at: location)
  }

  // MARK: - Applying the cursor

  private func apply() {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [weak self] in self?.apply() }
      return
    }
    let state = PreferencesManager.isSwiftShiftEnabled || trackingState != nil
      ? Self.resolve(observer: observer.cursorState, tracking: trackingState)
      : .idle
    guard state != currentState else { reassert(); return }
    let wasIdle = currentState == .idle
    currentState = state
    if state == .idle {
      stopReasserting()
      NSCursor.arrow.set()
      return
    }
    guard backgroundCursorEnabled else { return }
    cursor(for: state).set()
    if wasIdle { startReasserting() }
  }

  private func startReasserting() {
    let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.reassert() }) {
      activeMonitors.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.reassert(); return e }) {
      activeMonitors.append(m)
    }
    reassertTimer = Timer.scheduledTimer(withTimeInterval: Self.reassertInterval, repeats: true) { [weak self] _ in self?.reassert() }
  }

  private func stopReasserting() {
    activeMonitors.forEach(NSEvent.removeMonitor)
    activeMonitors = []
    reassertTimer?.invalidate()
    reassertTimer = nil
  }

  private func cursor(for state: CursorState) -> NSCursor {
    switch state {
    case .idle: return .arrow
    case .grab: return .openHand
    case .grabbing: return .closedHand
    case .resize(let quadrant): return Self.resizeCursor(for: quadrant)
    }
  }

  private static func resizeCursor(for quadrant: Quadrant?) -> NSCursor {
    if #available(macOS 15.0, *) {
      return .frameResize(position: frameResizePosition(for: quadrant), directions: .all)
    }
    // macOS 14: AppKit's private diagonal window-resize cursor, if present.
    let selector = NSSelectorFromString("_windowResizeNorthWestSouthEastCursor")
    if NSCursor.responds(to: selector), let cursor = NSCursor.perform(selector)?.takeUnretainedValue() as? NSCursor {
      return cursor
    }
    return .crosshair
  }
}
