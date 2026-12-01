import AppKit
import DiskKeeperCore
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

/// W7/U2: the Scan scope tab must lay out inside the window at 1000–1470 pt in en and the longer vi strings
/// (nothing may demand more width than it is offered, which is what clipped the label and help text).
@MainActor
final class ScanScopeSettingsRenderTests: XCTestCase {
    private func model() -> SettingsModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("adk-w7-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let m = SettingsModel(store: SettingsStore(fileURL: url), environment: .current(), probe: { .unknown })
        m.addExcludedPath(URL(fileURLWithPath: "/Users/someone/Library/Application Support/A/Very/Long/Folder/Name/That/Needs/Truncation"))
        return m
    }

    func testTheTabFitsAtBothWidthsInEnglishAndVietnamese() throws {
        let dir = ProcessInfo.processInfo.environment["ADK_SNAPSHOT_DIR"]
        for language in [AppLanguage.en, .vi] {
            L10n.apply(language)
            defer { L10n.apply(.en) }
            for width in [1000.0, 1470.0] {
                let host = NSHostingView(rootView: ScanScopeSettingsView(model: model()).frame(width: width, height: 900))
                host.frame = NSRect(x: 0, y: 0, width: width, height: 900)
                host.layoutSubtreeIfNeeded()
                XCTAssertLessThanOrEqual(host.fittingSize.width, width + 0.5, "\(language) \(width)")
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                if let dir {
                    try rep.representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: dir).appendingPathComponent("scan-scope-\(language)-\(Int(width)).png"))
                }
            }
        }
    }
}
