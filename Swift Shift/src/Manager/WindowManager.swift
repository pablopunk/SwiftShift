import Cocoa
import Accessibility
import os.log
struct WindowBounds {
    let topLeft: NSPoint
    let topRight: NSPoint
    let bottomLeft: NSPoint
    let bottomRight: NSPoint
}
struct AppIdentity {
    let bundleId: String?
    let processName: String?
    let pid: pid_t
}
class WindowManager {
    @discardableResult
    static func move(window: AXUIElement, to point: NSPoint) -> AXError {
        var p = point
        guard let v = AXValueCreate(.cgPoint, &p) else {
            os_log("WindowManager: AXValueCreate failed for cgPoint", log: .default, type: .error)
            return .cannotComplete
        }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v)
    }
    @discardableResult
    static func resize(window: AXUIElement, to s: CGSize, from o: NSPoint, shouldMoveOrigin: Bool = true) -> Bool {
        let moveResult = shouldMoveOrigin ? move(window: window, to: o) : .success
        var sz = s
        guard let v = AXValueCreate(.cgSize, &sz) else {
            os_log("WindowManager: AXValueCreate failed for cgSize", log: .default, type: .error)
            return false
        }
        let sizeResult = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, v)
        return moveResult == .success && sizeResult == .success
    }
    static func getSize(window: AXUIElement) -> NSSize? {
        var r: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &r) == .success,
              let r = r, CFGetTypeID(r) == AXValueGetTypeID() else {
            os_log("WindowManager: AXValueCopyAttributeValue failed for kAXSizeAttribute", log: .default, type: .error)
            return nil
        }
        var s: CGSize = .zero
        guard AXValueGetValue(r as! AXValue, .cgSize, &s) else {
            os_log("WindowManager: AXValueGetValue failed for cgSize", log: .default, type: .error)
            return nil
        }
        return NSSize(width: s.width, height: s.height)
    }
    static func getVisibleWindowRects(excluding excludedWindow: AXUIElement? = nil) -> [CGRect] {
        let excludedRect: CGRect? = {
            guard let window = excludedWindow, let position = getPosition(window: window), let size = getSize(window: window) else { return nil }
            return CGRect(origin: position, size: size)
        }()
        let windowInfo = CGWindowListCopyWindowInfo([.excludeDesktopElements, .optionOnScreenOnly], kCGNullWindowID) as? [[String: AnyObject]] ?? []
        return windowInfo.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int ?? 0) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != NSRunningApplication.current.processIdentifier,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width > 1, rect.height > 1 else { return nil }
            let app = NSRunningApplication(processIdentifier: pid)
            let bid = app?.bundleIdentifier
            let pname = processName(for: pid)
            if PreferencesManager.isAppOrProcessIgnored(bundleId: bid, processName: pname) { return nil }
            if let excludedRect = excludedRect, rect.equalTo(excludedRect) { return nil }
            return rect
        }
    }
    static func getCurrentWindow() -> AXUIElement? {
        guard let ev = CGEvent(source: nil) else { return nil }
        return getCurrentWindow(at: ev.location)
    }
    static func getCurrentWindow(at mouseLocation: NSPoint) -> AXUIElement? {
        let hit = screenHitTest(at: mouseLocation)
        if !hit.coveredByOwnWindow {
            let sys = AXUIElementCreateSystemWide(); var el: AXUIElement?
            if AXUIElementCopyElementAtPosition(sys, Float(mouseLocation.x), Float(mouseLocation.y), &el) == .success, let el = el, let w = getWindow(from: el) {
                var pid: pid_t = 0; AXUIElementGetPid(w, &pid)
                if pid != NSRunningApplication.current.processIdentifier { return w }
            }
        }
        guard let top = hit.window else { return nil }
        return accessibilityWindow(of: top.pid, matching: top.bounds, containing: mouseLocation)
    }

    /// A window as the window server lists it, in Core Graphics coordinates (origin top-left).
    struct ScreenWindow: Equatable {
        let pid: pid_t
        let bounds: CGRect
    }

    struct ScreenHit: Equatable {
        /// The front-most app window under the point, SwiftShift's own windows skipped.
        let window: ScreenWindow?
        /// A SwiftShift window (the drawn gesture cursor, Settings) is in front of `window`.
        /// Accessibility hit-testing would then answer with SwiftShift itself.
        let coveredByOwnWindow: Bool
    }

    /// Finds what's under `point` from the window server's on-screen list, which is ordered front to back.
    /// Only app windows count: layers from normal up to (not including) the Dock. That skips the Dock's
    /// invisible full-screen window, the menu bar, cursor-level overlays and the desktop.
    static func screenHitTest(at point: CGPoint) -> ScreenHit {
        let entries = (CGWindowListCopyWindowInfo([.excludeDesktopElements, .optionOnScreenOnly], kCGNullWindowID) as? [[String: AnyObject]] ?? [])
            .compactMap { info -> (pid: pid_t, layer: Int, alpha: Double, bounds: CGRect)? in
                guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                      let bDict = info[kCGWindowBounds as String] as? [String: CGFloat],
                      let bounds = CGRect(dictionaryRepresentation: bDict as CFDictionary) else { return nil }
                return (pid, info[kCGWindowLayer as String] as? Int ?? 0, info[kCGWindowAlpha as String] as? Double ?? 1, bounds)
            }
        return hitTest(entries, at: point, ownPID: NSRunningApplication.current.processIdentifier)
    }

    static func hitTest(_ entries: [(pid: pid_t, layer: Int, alpha: Double, bounds: CGRect)], at point: CGPoint, ownPID: pid_t) -> ScreenHit {
        let appLayers = Int(CGWindowLevelForKey(.normalWindow))..<Int(CGWindowLevelForKey(.dockWindow))
        var covered = false
        for e in entries where e.bounds.contains(point) && e.alpha > 0 {
            if e.pid == ownPID { covered = true; continue }
            guard appLayers.contains(e.layer) else { continue }
            return ScreenHit(window: ScreenWindow(pid: e.pid, bounds: e.bounds), coveredByOwnWindow: covered)
        }
        return ScreenHit(window: nil, coveredByOwnWindow: covered)
    }

    /// Whether the pointer is over a window SwiftShift may move: another app's window, not the desktop,
    /// menu bar or Dock, and not an ignored app.
    static func isMovableWindow(at point: CGPoint) -> Bool {
        guard let top = screenHitTest(at: point).window else { return false }
        return !PreferencesManager.isAppOrProcessIgnored(bundleId: NSRunningApplication(processIdentifier: top.pid)?.bundleIdentifier, processName: processName(for: top.pid))
    }

    private static func accessibilityWindow(of pid: pid_t, matching bounds: CGRect, containing point: CGPoint) -> AXUIElement? {
        var val: AnyObject?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &val) == .success,
              let windows = val as? [AXUIElement] else { return nil }
        let frames = windows.map { w -> CGRect? in
            guard let pos = getPosition(window: w), let size = getSize(window: w) else { return nil }
            return CGRect(origin: pos, size: size)
        }
        // Exact frame first: overlapping windows of the same app both contain the point.
        if let i = frames.firstIndex(where: { $0.map { abs($0.minX - bounds.minX) < 1 && abs($0.minY - bounds.minY) < 1 && abs($0.width - bounds.width) < 1 && abs($0.height - bounds.height) < 1 } ?? false }) {
            return windows[i]
        }
        if let i = frames.firstIndex(where: { $0?.contains(point) ?? false }) { return windows[i] }
        return nil
    }
    private static func getWindow(from element: AXUIElement) -> AXUIElement? {
        var r: AnyObject?; AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &r)
        if r as? String == kAXWindowRole { return element }
        var p: AnyObject?; AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &p)
        guard let p = p, CFGetTypeID(p as CFTypeRef) == AXUIElementGetTypeID() else {
            os_log("WindowManager: getWindow parent is not an AXUIElement", log: .default, type: .error)
            return nil
        }
        return getWindow(from: p as! AXUIElement)
    }
    static func focus(window: AXUIElement) {
        activateApplicationOfWindow(window)
        setFocusedWindowAttributeForApplicationElementToWindow(window)
        setMainAndFocusedAttributesOnWindowToTrue(window)
        raiseWindowViaRaiseAction(window)
    }
    private static func applicationElementOfWindow(_ window: AXUIElement) -> AXUIElement? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, pid != 0 else { return nil }
        return AXUIElementCreateApplication(pid)
    }
    private static func activateApplicationOfWindow(_ window: AXUIElement) {
        _ = getNSApplication(from: window)?.activate(options: .activateIgnoringOtherApps)
    }
    private static func setFocusedWindowAttributeForApplicationElementToWindow(_ window: AXUIElement) {
        guard let app = applicationElementOfWindow(window) else { return }
        AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, window)
    }
    private static func setMainAndFocusedAttributesOnWindowToTrue(_ window: AXUIElement) {
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }
    private static func raiseWindowViaRaiseAction(_ window: AXUIElement) {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
    static func getNSApplication(from element: AXUIElement) -> NSRunningApplication? {
        var pid: pid_t = 0; AXUIElementGetPid(element, &pid); return NSRunningApplication(processIdentifier: pid)
    }
    static func isIgnoredApp(at mouseLocation: NSPoint) -> Bool {
        let identity = appIdentityAtLocation(mouseLocation)
        // Unknown app: stay safe and don't grab it (previous behaviour).
        guard identity != nil else { return true }
        return PreferencesManager.isAppOrProcessIgnored(bundleId: identity?.bundleId, processName: identity?.processName)
    }
    static func bundleIdentifierAtLocation(_ mouseLocation: NSPoint) -> String? {
        return appIdentityAtLocation(mouseLocation)?.bundleId
    }
    /// Bundle + process identity for whatever is under the cursor.
    /// Needed because games like Minecraft Java run as bare `java` with no bundle.
    static func appIdentityAtLocation(_ mouseLocation: NSPoint) -> AppIdentity? {
        let hit = screenHitTest(at: mouseLocation)
        if !hit.coveredByOwnWindow {
            let sys = AXUIElementCreateSystemWide(); var el: AXUIElement?
            if AXUIElementCopyElementAtPosition(sys, Float(mouseLocation.x), Float(mouseLocation.y), &el) == .success, let el = el {
                var pid: pid_t = 0
                if AXUIElementGetPid(el, &pid) == .success, pid != NSRunningApplication.current.processIdentifier {
                    let app = NSRunningApplication(processIdentifier: pid)
                    return AppIdentity(bundleId: app?.bundleIdentifier, processName: processName(for: pid), pid: pid)
                }
            }
        }
        guard let pid = hit.window?.pid else { return nil }
        return AppIdentity(bundleId: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, processName: processName(for: pid), pid: pid)
    }
    /// Lowercased executable name, e.g. `java` for Minecraft Java Edition.
    static func processName(for pid: pid_t) -> String? {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        if let exe = app.executableURL?.deletingPathExtension().lastPathComponent.lowercased(), !exe.isEmpty {
            return exe
        }
        if let name = app.localizedName?.lowercased(), !name.isEmpty {
            return name
        }
        return nil
    }
    /// True when a window should never be moved: ignored app/process or fullscreen.
    static func shouldIgnoreWindow(_ window: AXUIElement) -> Bool {
        if let app = getNSApplication(from: window) {
            if PreferencesManager.isAppOrProcessIgnored(bundleId: app.bundleIdentifier, processName: processName(for: app.processIdentifier)) {
                return true
            }
        }
        return isFullscreenWindow(window)
    }
    /// Fullscreen (native or borderless) windows are left alone, like Wield
    /// and GridMoveForMac do. Checks AXFullScreen first, then geometry.
    static func isFullscreenWindow(_ window: AXUIElement) -> Bool {
        var full: AnyObject?
        if AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &full) == .success {
            if let num = full as? NSNumber, num.boolValue { return true }
            if let b = full as? Bool, b { return true }
        }
        guard let pos = getPosition(window: window), let size = getSize(window: window) else { return false }
        let rect = CGRect(origin: pos, size: CGSize(width: size.width, height: size.height))
        for screen in NSScreen.screens {
            if isFullscreenRect(windowRect: rect, screenFrame: screen.frame) { return true }
        }
        return false
    }
    /// Pure helper, unit-tested. Tolerance covers 1-2px rounding on borderless games.
    static func isFullscreenRect(windowRect: CGRect, screenFrame: CGRect, tolerance: CGFloat = 2) -> Bool {
        return abs(windowRect.origin.x - screenFrame.origin.x) <= tolerance
            && abs(windowRect.origin.y - screenFrame.origin.y) <= tolerance
            && abs(windowRect.width - screenFrame.width) <= tolerance
            && abs(windowRect.height - screenFrame.height) <= tolerance
    }
    static func convertYCoordinateBecauseTheAreTwoFuckingCoordinateSystems(point: NSPoint) -> NSPoint {
        return NSPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
    }
    static func getPosition(window: AXUIElement) -> NSPoint? {
        var r: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &r) == .success,
              let r = r, CFGetTypeID(r) == AXValueGetTypeID() else {
            os_log("WindowManager: AXValueCopyAttributeValue failed for kAXPositionAttribute", log: .default, type: .error)
            return nil
        }
        var p: CGPoint = .zero
        guard AXValueGetValue(r as! AXValue, .cgPoint, &p) else {
            os_log("WindowManager: AXValueGetValue failed for cgPoint", log: .default, type: .error)
            return nil
        }
        return NSPoint(x: p.x, y: p.y)
    }
    static func getWindowBounds(windowLocation: NSPoint, windowSize: CGSize) -> WindowBounds {
        let fixed = convertYCoordinateBecauseTheAreTwoFuckingCoordinateSystems(point: windowLocation)
        return WindowBounds(topLeft: fixed, topRight: NSPoint(x: fixed.x + windowSize.width, y: fixed.y), bottomLeft: NSPoint(x: fixed.x, y: fixed.y - windowSize.height), bottomRight: NSPoint(x: fixed.x + windowSize.width, y: fixed.y - windowSize.height))
    }
}
