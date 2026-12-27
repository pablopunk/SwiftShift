import XCTest
import AppKit
@testable import Swift_Shift_Dev

final class CursorManagerTests: XCTestCase {

    func testObserverPrefixShowsOpenHand() {
        var s = GestureObserverState()
        XCTAssertEqual(s.cursorState, .idle)
        s.flagsChanged(prefixHeld: true)
        XCTAssertEqual(s.cursorState, .grab)
        s.flagsChanged(prefixHeld: false)
        XCTAssertEqual(s.cursorState, .idle)
    }

    func testObserverPrefixDragShowsClosedHandUntilMouseUp() {
        var s = GestureObserverState()
        s.flagsChanged(prefixHeld: true)
        s.leftMouseDown()
        XCTAssertEqual(s.cursorState, .grabbing)
        // Releasing the keys mid-drag keeps the closed hand: the native drag continues.
        s.flagsChanged(prefixHeld: false)
        XCTAssertEqual(s.cursorState, .grabbing)
        s.leftMouseUp()
        XCTAssertEqual(s.cursorState, .idle)
    }

    func testPlainClickDoesNotGrab() {
        var s = GestureObserverState()
        s.leftMouseDown()
        XCTAssertEqual(s.cursorState, .idle)
    }

    func testKeyPressWithPrefixCancelsOpenHand() {
        var s = GestureObserverState()
        s.flagsChanged(prefixHeld: true)
        s.keyDown()
        XCTAssertEqual(s.cursorState, .idle)
    }

    func testTrackingBeatsObserver() {
        XCTAssertEqual(CursorManager.resolve(observer: .grab, tracking: .resize(nil)), .resize(nil))
        XCTAssertEqual(CursorManager.resolve(observer: .grabbing, tracking: .resize(.topLeft)), .resize(.topLeft))
        XCTAssertEqual(CursorManager.resolve(observer: .grab, tracking: nil), .grab)
    }

    func testNativeDragPrefixIsExactlyControlCommand() {
        XCTAssertTrue(CursorManager.isNativeDragPrefix([.control, .command]))
        XCTAssertTrue(CursorManager.isNativeDragPrefix([.control, .command, .capsLock]))
        XCTAssertFalse(CursorManager.isNativeDragPrefix([.command]))
        XCTAssertFalse(CursorManager.isNativeDragPrefix([.control, .command, .shift]))
        XCTAssertFalse(CursorManager.isNativeDragPrefix([.control, .option]))
    }

    func testResizePositionFollowsQuadrant() throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("frameResize needs macOS 15") }
        XCTAssertEqual(CursorManager.frameResizePosition(for: nil), .bottomRight)
        XCTAssertEqual(CursorManager.frameResizePosition(for: .center), .bottomRight)
        XCTAssertEqual(CursorManager.frameResizePosition(for: .topLeft), .topLeft)
        XCTAssertEqual(CursorManager.frameResizePosition(for: .left), .left)
        XCTAssertEqual(CursorManager.frameResizePosition(for: .bottom), .bottom)
    }

    func testOverlayPutsHotSpotUnderPointer() {
        // 32x32 image, hot spot 15,16 from the top-left; pointer at (100, 200) in AppKit coordinates.
        let origin = CursorOverlayWindow.origin(for: NSPoint(x: 100, y: 200), hotSpot: NSPoint(x: 15, y: 16), size: NSSize(width: 32, height: 32))
        XCTAssertEqual(origin, NSPoint(x: 85, y: 184))
    }

    func testOpenHandOnlyOverAWindow() {
        var s = GestureObserverState()
        s.flagsChanged(prefixHeld: true)
        s.pointerMoved(overWindow: false)
        XCTAssertEqual(s.cursorState, .idle)
        s.leftMouseDown()
        XCTAssertEqual(s.cursorState, .idle, "a click on the desktop doesn't start a drag")
        s.leftMouseUp()
        s.pointerMoved(overWindow: true)
        XCTAssertEqual(s.cursorState, .grab)
        s.leftMouseDown()
        s.pointerMoved(overWindow: false)
        XCTAssertEqual(s.cursorState, .grabbing, "a drag keeps the closed hand even off the window")
    }

    func testHitTestSkipsOwnOverlayDockAndMenuBar() {
        let own: pid_t = 1, dock: pid_t = 2, app: pid_t = 3, back: pid_t = 4
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let win = CGRect(x: 100, y: 100, width: 800, height: 600)
        let entries: [(pid: pid_t, layer: Int, alpha: Double, bounds: CGRect)] = [
            (own, Int(CGWindowLevelForKey(.cursorWindow)), 1, CGRect(x: 490, y: 290, width: 32, height: 32)),
            (dock, Int(CGWindowLevelForKey(.dockWindow)), 1, screen),
            (dock, Int(CGWindowLevelForKey(.mainMenuWindow)), 1, CGRect(x: 0, y: 0, width: 2560, height: 30)),
            (app, 0, 1, win),
            (back, 0, 1, screen),
        ]
        let hit = WindowManager.hitTest(entries, at: CGPoint(x: 500, y: 300), ownPID: own)
        XCTAssertEqual(hit.window, WindowManager.ScreenWindow(pid: app, bounds: win))
        XCTAssertTrue(hit.coveredByOwnWindow)

        let elsewhere = WindowManager.hitTest(entries, at: CGPoint(x: 50, y: 50), ownPID: own)
        XCTAssertEqual(elsewhere.window?.pid, back)
        XCTAssertFalse(elsewhere.coveredByOwnWindow)

        XCTAssertNil(WindowManager.hitTest(Array(entries.prefix(3)), at: CGPoint(x: 500, y: 300), ownPID: own).window, "desktop only")
    }
}
