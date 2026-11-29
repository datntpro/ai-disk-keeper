import Foundation
import XCTest
@testable import AIDiskKeeperUI

final class ReduceTransparencyTests: XCTestCase {
    /// Bars and materials go through `.adkBarBackground()`; nothing else may use `.bar` / `Material`.
    func testNoRawMaterialOutsideModifier() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/AIDiskKeeperUI")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "ReduceTransparency.swift" }
        XCTAssertFalse(files.isEmpty)
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            XCTAssertFalse(text.contains(".background(.bar)"), f.lastPathComponent)
            XCTAssertFalse(text.contains("Material"), f.lastPathComponent)
            XCTAssertFalse(text.contains("ultraThin") || text.contains(".regularMaterial"), f.lastPathComponent)
        }
    }
}

final class ADKElevationTests: XCTestCase {
    func testFlatHasNoShadowAndOthersDo() {
        for dark in [false, true] {
            XCTAssertNil(ADKElevation.flat.shadow(dark: dark))
            XCTAssertNotNil(ADKElevation.raised.shadow(dark: dark))
            XCTAssertNotNil(ADKElevation.overlay.shadow(dark: dark))
        }
        XCTAssertGreaterThan(ADKElevation.overlay.shadow(dark: false)!.radius, ADKElevation.raised.shadow(dark: false)!.radius)
        XCTAssertTrue(ADKElevation.flat.hasHairline)
        XCTAssertFalse(ADKElevation.overlay.hasHairline)
    }
}
