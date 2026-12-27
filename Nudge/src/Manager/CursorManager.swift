import AppKit
import os

// Private window-server API. With `SetsCursorInBackground` on, `NSCursor.set()` changes
// the system cursor even though Nudge is a background (LSUIElement) app.
// No public API does this.
private typealias CGSConnectionID = Int32
@_silgen_name("_CGSDefaultConnection")
private func _CGSDefaultConnection() -> CGSConnectionID
@_silgen_name("CGSSetConnectionProperty")
@discardableResult
private func CGSSetConnectionProperty(_ cid: CGSConnectionID, _ target: CGSConnectionID, _ key: CFString, _ value: CFTypeRef) -> Int32

/// SkyLight's global cursor visibility (non-zero = visible). Looked up at runtime so a missing symbol only disables the re-hide guard.
private let cursorIsVisible: (@convention(c) () -> Int32)? = {
  guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
        let symbol = dlsym(handle, "SLCursorIsVisible") else { return nil }
  return unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)
}()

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
  /// A movable window is under the pointer: the open hand doesn't show over the desktop, menu bar or Dock.
  var overWindow = true
  var leftDragging = false

  var cursorState: CursorState {
    if leftDragging { return .grabbing }
    if prefixHeld && overWindow { return .grab }
    return .idle
  }

  mutating func flagsChanged(prefixHeld held: Bool) {
    prefixHeld = held
  }

  mutating func pointerMoved(overWindow over: Bool) {
    overWindow = over
  }

  /// A left click with the prefix held on a window starts the native drag; anything else is a normal click.
  mutating func leftMouseDown() {
    leftDragging = prefixHeld && overWindow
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
/// and the frame-resize cursor while Nudge resizes.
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
  /// Window hit-test every 4th tick (30 Hz) while the prefix is held: about 0.6 ms each.
  private static let windowCheckEveryTicks = 4
  /// Re-hides allowed per hidden period. Normal reappearances are rare; this only stops a runaway
  /// (about half a second of hides that don't take) from piling up hides that might never be undone.
  private static let maxExtraHides = 64
  /// How long a freshly shown overlay gets before its occlusion state counts: it reads "not visible"
  /// for about 20 ms after `orderFrontRegardless`.
  private static let overlaySettleTime: CFTimeInterval = 0.15
  private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Nudge", category: "cursor")

  private var observer = GestureObserverState()
  private var trackingState: CursorState?
  private(set) var currentState: CursorState = .idle
  private var baseMonitors: [Any] = []
  private var activeMonitors: [Any] = []
  private var pointerTimer: Timer?
  private var ticks = 0
  private var lastCheckedLocation = CGPoint(x: -1, y: -1)
  private var systemCursorHidden = false
  private var extraHides = 0
  private var overlayShownAt: CFTimeInterval = 0
  private lazy var overlay = CursorOverlayWindow()
  private var enabledObserver: Any?
  private var systemObservers: [Any] = []
  private lazy var backgroundCursorEnabled: Bool = {
    let cid = _CGSDefaultConnection()
    return CGSSetConnectionProperty(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
  }()

  private init() {
    installBaseMonitors()
    enabledObserver = NotificationCenter.default.addObserver(forName: .nudgeEnabledDidChange, object: nil, queue: .main) { [weak self] _ in
      self?.reset()
    }
    // Key releases during sleep or a lock can go unseen: drop the drawn cursor and start clean.
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
      systemObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.reset() })
    }
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.activeSpaceDidChangeNotification] {
      systemObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.resyncWithHardware() })
    }
  }

  // MARK: - Static helpers (pure, unit-tested)

  static func resolve(observer: CursorState, tracking: CursorState?) -> CursorState {
    tracking ?? observer
  }

  static func isNativeDragPrefix(_ flags: NSEvent.ModifierFlags) -> Bool {
    flags.nudgeShortcutFlags == nativeDragPrefix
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

  /// A Nudge move/resize started. It takes priority over the prefix observer.
  func beginTracking(_ action: MouseAction, quadrant: Quadrant?) {
    switch action {
    case .move: trackingState = .grabbing
    case .resize: trackingState = .resize(quadrant)
    case .none: trackingState = nil
    }
    apply()
  }

  /// The Nudge gesture ended. Hand back to the prefix observer (open hand if the prefix is still held).
  func endTracking() {
    trackingState = nil
    observer.leftMouseUp()
    updatePrefix(NSEvent.modifierFlags)
    apply()
  }

  /// Keeps the drawn cursor under the pointer and the real one hidden.
  func reassert() {
    guard currentState != .idle else { return }
    overlay.follow(NSEvent.mouseLocation)
    keepSystemCursorHidden()
  }

  /// The real cursor may only stay hidden while the drawn one is actually on screen. If the overlay
  /// was ordered out or is covered (another window above cursor level, the display asleep), show the
  /// real cursor instead: two cursors are better than none.
  private func syncSystemCursorWithOverlay() {
    guard currentState != .idle else { return }
    if !overlay.isVisible { overlay.orderFrontRegardless() }
    let settling = CACurrentMediaTime() - overlayShownAt < Self.overlaySettleTime
    if overlay.isVisible && (settling || overlay.occlusionState.contains(.visible)) {
      hideSystemCursor()
    } else {
      if systemCursorHidden { Self.log.info("Gesture cursor overlay not on screen; showing the system cursor") }
      showSystemCursor()
    }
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
    systemObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    systemObservers = []
  }

  /// Re-reads the real modifier and left-button state, in case a release was never delivered
  /// (Secure Input, sleep, lock, a Space switch). Returns true if the observer state changed.
  @discardableResult
  private func resyncWithHardware() -> Bool {
    let before = observer
    if observer.leftDragging, NSEvent.pressedMouseButtons & 1 == 0 { observer.leftMouseUp() }
    // Only clears a stale "held": a ⌃⌘ key shortcut drops the prefix on purpose (see `keyDown`).
    if !observer.leftDragging, observer.prefixHeld, !Self.isNativeDragPrefix(NSEvent.modifierFlags) {
      updatePrefix(NSEvent.modifierFlags)
    }
    guard observer != before else { return false }
    apply()
    return true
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
      updatePrefix(event.modifierFlags)
    case .leftMouseDown:
      updatePrefix(event.modifierFlags)
      observer.leftMouseDown()
    case .leftMouseUp:
      observer.leftMouseUp()
      updatePrefix(NSEvent.modifierFlags)
    case .keyDown:
      observer.keyDown()
    default:
      return
    }
    apply()
  }

  private func updatePrefix(_ flags: NSEvent.ModifierFlags) {
    let held = Self.isNativeDragPrefix(flags)
      && PreferencesManager.isNudgeEnabled
      && UserDefaults.standard.bool(forKey: Self.nativeDragDefaultsKey)
    observer.flagsChanged(prefixHeld: held)
    if held { checkPointer(force: true) }
  }

  /// While the prefix is held, follows whether the pointer is over a movable window.
  private func checkPointer(force: Bool = false) {
    guard observer.prefixHeld, !observer.leftDragging, trackingState == nil else { return }
    let location = CGEvent(source: nil)?.location ?? .zero
    guard force || location != lastCheckedLocation else { return }
    lastCheckedLocation = location
    observer.pointerMoved(overWindow: WindowManager.isMovableWindow(at: location))
  }

  // MARK: - Applying the cursor

  private func apply() {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [weak self] in self?.apply() }
      return
    }
    defer { updatePointerWatch() }
    let state = PreferencesManager.isNudgeEnabled || trackingState != nil
      ? Self.resolve(observer: observer.cursorState, tracking: trackingState)
      : .idle
    guard state != currentState else { reassert(); return }
    let wasIdle = currentState == .idle
    currentState = state
    if state == .idle {
      overlay.orderOut(nil)
      showSystemCursor()
      return
    }
    // Hiding the cursor from a background app needs the same private connection property.
    guard backgroundCursorEnabled else { return }
    overlay.show(cursor(for: state), at: NSEvent.mouseLocation)
    if wasIdle { overlayShownAt = CACurrentMediaTime() }
    syncSystemCursorWithOverlay()
  }

  /// Global while Nudge's connection holds it: other apps can't unhide it, and the
  /// window server shows it again if Nudge quits or crashes.
  private func hideSystemCursor() {
    guard !systemCursorHidden else { return }
    systemCursorHidden = CGDisplayHideCursor(CGMainDisplayID()) == .success
  }

  private func showSystemCursor() {
    guard systemCursorHidden else { return }
    CGDisplayShowCursor(CGMainDisplayID())
    // Undo extra hides from `keepSystemCursorHidden`, but only while the cursor is still hidden,
    // so this can't show it more times than it was hidden. `maxExtraHides` bounds what can be left over.
    while extraHides > 0, let isVisible = cursorIsVisible, isVisible() == 0 {
      CGDisplayShowCursor(CGMainDisplayID())
      extraHides -= 1
    }
    extraHides = 0
    systemCursorHidden = false
  }

  /// Something can show the real cursor again while the gesture cursor is drawn, and then both show.
  /// Hide it again on the next tick, and log it so the cause can be traced.
  private func keepSystemCursorHidden() {
    guard systemCursorHidden, extraHides < Self.maxExtraHides, let isVisible = cursorIsVisible, isVisible() != 0 else { return }
    let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
    Self.log.info("System cursor came back while hidden (frontmost: \(app, privacy: .private)); hiding again")
    if CGDisplayHideCursor(CGMainDisplayID()) == .success { extraHides += 1 }
  }

  /// Watches the pointer while the prefix is held (open hand only over windows) or a cursor is drawn.
  private func updatePointerWatch() {
    let needed = observer.prefixHeld || currentState != .idle
    if needed, pointerTimer == nil {
      let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
      if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.reassert() }) {
        activeMonitors.append(m)
      }
      if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.reassert(); return e }) {
        activeMonitors.append(m)
      }
      let timer = Timer(timeInterval: Self.followInterval, repeats: true) { [weak self] _ in self?.tick() }
      RunLoop.main.add(timer, forMode: .common)
      pointerTimer = timer
    } else if !needed, pointerTimer != nil {
      stopReasserting()
    }
  }

  private func tick() {
    reassert()
    ticks &+= 1
    guard ticks % Self.windowCheckEveryTicks == 0 else { return }
    syncSystemCursorWithOverlay()
    if resyncWithHardware() { return }
    let before = observer.cursorState
    checkPointer()
    if observer.cursorState != before { apply() }
  }

  private func stopReasserting() {
    activeMonitors.forEach(NSEvent.removeMonitor)
    activeMonitors = []
    pointerTimer?.invalidate()
    pointerTimer = nil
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
