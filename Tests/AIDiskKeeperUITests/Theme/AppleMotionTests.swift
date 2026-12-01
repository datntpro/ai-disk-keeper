import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class AppleMotionTests: XCTestCase {
    func testReduceMotionRemovesAnimation() {
        XCTAssertNil(AppleMotion.animation(AppleMotion.toggle, reduceMotion: true))
        XCTAssertNotNil(AppleMotion.animation(AppleMotion.toggle, reduceMotion: false))
    }

    func testSpecConstantsMatchDesign() {
        // Exact values from the motion spec; a change here is a deliberate design change.
        XCTAssertEqual(AppleMotion.pressScale, 0.97, accuracy: 1e-9)
        XCTAssertEqual(AppleMotion.tickFromScale, 0.6, accuracy: 1e-9)
        XCTAssertEqual(AppleMotion.rowStagger, 0.075, accuracy: 1e-9)
        XCTAssertEqual(AppleMotion.rowSlide, 8, accuracy: 1e-9)
    }

    func testRowDelayIsCapped() {
        XCTAssertEqual(AppleMotion.rowDelay(index: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(AppleMotion.rowDelay(index: 2), 0.15, accuracy: 1e-9)
        for i in [4, 12, 200, 100_000] {
            XCTAssertLessThanOrEqual(AppleMotion.rowDelay(index: i), AppleMotion.rowStaggerMax)
        }
        XCTAssertEqual(AppleMotion.rowDelay(index: 200), AppleMotion.rowStaggerMax, accuracy: 1e-9)
        XCTAssertLessThan(AppleMotion.rowEntranceTotal, 1.0)
    }

    func testPressableButtonStyleRenders() {
        let r = ImageRenderer(content: Button("Rescan") {}.adkPressable())
        XCTAssertNotNil(r.cgImage)
    }

    func testStaggeredRowRenders() {
        // active:false is the static-render path: the row must draw in its final position.
        let r = ImageRenderer(content: Text(verbatim: "row").appleStaggeredAppear(index: 3, active: false))
        XCTAssertNotNil(r.cgImage)
    }

    func testSuccessMarkRenders() {
        let r = ImageRenderer(content: AppleSuccessMark(active: false))
        XCTAssertNotNil(r.cgImage)
    }

    func testSheetEntranceRenders() {
        let r = ImageRenderer(content: Text(verbatim: "sheet").appleSheetEntrance(active: false))
        XCTAssertNotNil(r.cgImage)
    }
}
