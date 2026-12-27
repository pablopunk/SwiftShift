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
///
/// The app under the pointer keeps setting its own cursor on every mouse move, so setting
/// ours with `NSCursor.set()` flickers. Instead the real cursor is hidden and the gesture
/// cursor is drawn in a click-through window that follows the pointer. Overriding the
/// system cursors (as Mousecape does) doesn't work: macOS ignores it for the arrow and I-beam.
final class CursorManager {
  static let shared = CursorManager()

  /// macOS's built-in "drag any window with ⌃⌘ + click" gesture (`defaults write -g NSWindowShouldDragOnGesture -bool true`).
  static let nativeDragPrefix: NSEvent.ModifierFlags = [.control, .command]
  private static let nativeDragDefaultsKey = "NSWindowShouldDragOnGesture"
  /// Fallback position refresh while a gesture is active, in case no mouse event arrives
  /// (e.g. during the native window drag).
  private static let followInterval: TimeInterval = 1.0 / 120.0

  private var observer = GestureObserverState()
  private var trackingState: CursorState?
  private(set) var currentState: CursorState = .idle
  private var baseMonitors: [Any] = []
  private var activeMonitors: [Any] = []
  private var followTimer: Timer?
  private var systemCursorHidden = false
  private lazy var overlay = CursorOverlayWindow()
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

  /// Keeps the drawn cursor under the pointer.
  func reassert() {
    guard currentState != .idle else { return }
    overlay.follow(NSEvent.mouseLocation)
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
      overlay.orderOut(nil)
      showSystemCursor()
      return
    }
    // Hiding the cursor from a background app needs the same private connection property.
    guard backgroundCursorEnabled else { return }
    overlay.show(cursor(for: state), at: NSEvent.mouseLocation)
    hideSystemCursor()
    if wasIdle { startReasserting() }
  }

  /// Global while SwiftShift's connection holds it: other apps can't unhide it, and the
  /// window server shows it again if SwiftShift quits or crashes.
  private func hideSystemCursor() {
    guard !systemCursorHidden else { return }
    systemCursorHidden = CGDisplayHideCursor(CGMainDisplayID()) == .success
  }

  private func showSystemCursor() {
    guard systemCursorHidden else { return }
    CGDisplayShowCursor(CGMainDisplayID())
    systemCursorHidden = false
  }

  private func startReasserting() {
    let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.reassert() }) {
      activeMonitors.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.reassert(); return e }) {
      activeMonitors.append(m)
    }
    let timer = Timer(timeInterval: Self.followInterval, repeats: true) { [weak self] _ in self?.reassert() }
    RunLoop.main.add(timer, forMode: .common)
    followTimer = timer
  }

  private func stopReasserting() {
    activeMonitors.forEach(NSEvent.removeMonitor)
    activeMonitors = []
    followTimer?.invalidate()
    followTimer = nil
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

/// Borderless, click-through window at cursor level that draws the gesture cursor.
final class CursorOverlayWindow: NSPanel {
  private let imageView = NSImageView()
  private var hotSpot = NSPoint.zero

  init() {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 32, height: 32), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    ignoresMouseEvents = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    animationBehavior = .none
    level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.cursorWindow)))
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    imageView.imageScaling = .scaleProportionallyUpOrDown
    contentView = imageView
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  func show(_ cursor: NSCursor, at location: NSPoint) {
    let scale = Self.cursorScale
    let size = NSSize(width: cursor.image.size.width * scale, height: cursor.image.size.height * scale)
    imageView.image = cursor.image
    hotSpot = NSPoint(x: cursor.hotSpot.x * scale, y: cursor.hotSpot.y * scale)
    setContentSize(size)
    follow(location)
    orderFrontRegardless()
  }

  /// `location` is in AppKit screen coordinates; the hot spot is measured from the image's top-left.
  func follow(_ location: NSPoint) {
    setFrameOrigin(Self.origin(for: location, hotSpot: hotSpot, size: frame.size))
  }

  static func origin(for location: NSPoint, hotSpot: NSPoint, size: NSSize) -> NSPoint {
    NSPoint(x: (location.x - hotSpot.x).rounded(), y: (location.y - (size.height - hotSpot.y)).rounded())
  }

  /// The Accessibility "Pointer size" setting (1 = default).
  private static var cursorScale: CGFloat {
    let value = UserDefaults(suiteName: "com.apple.universalaccess")?.double(forKey: "mouseDriverCursorSize") ?? 0
    return value >= 1 ? CGFloat(value) : 1
  }
}
