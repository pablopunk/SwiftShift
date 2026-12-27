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
}
