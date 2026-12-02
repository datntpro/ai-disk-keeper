import AppKit
import DiskKeeperCore
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

/// W6: the Worktrees toolbar, the AI Tools / Build caches filter row and the Large & Old filter menus must lay out
/// inside the narrowest detail pane (the window's 1040 pt minimum minus sidebar and inspector leaves 560 pt) in en
/// and the longer vi strings. A view that demands more width than it is offered is what clipped labels and buttons.
@MainActor
final class NarrowWidthRenderTests: XCTestCase {
    private static let width: CGFloat = 560

    /// The width the view needs when offered `width` pt: a flexible view (truncating text, ViewThatFits that can fall
    /// back to a narrower layout) answers <= `width`; one with rigid content (fixedSize, minWidth) answers more.
    /// The view is deliberately NOT wrapped in a fixed frame, which would hide any overflow.
    private func requiredWidth(_ view: some View, offered width: CGFloat = NarrowWidthRenderTests.width) -> CGFloat {
        let host = NSHostingController(rootView: view)
        return host.sizeThatFits(in: CGSize(width: width, height: 2000)).width
    }

    private func assertFits(_ name: String, _ view: some View, file: StaticString = #filePath, line: UInt = #line) {
        for language in [AppLanguage.en, .vi] {
            L10n.apply(language)
            defer { L10n.apply(.en) }
            XCTAssertLessThanOrEqual(requiredWidth(view), Self.width + 0.5, "\(name) \(language)", file: file, line: line)
        }
    }

    /// Negative control: the helper must notice a view that cannot fit, or the tests below prove nothing.
    func testHelperFailsForATooWideView() {
        let wide = HStack { Text(String(repeating: "wide ", count: 400)).fixedSize() }
        XCTAssertGreaterThan(requiredWidth(wide), Self.width)
        let rigid = HStack { Color.clear.frame(minWidth: 900, minHeight: 10) }
        XCTAssertGreaterThan(requiredWidth(rigid), Self.width)
        let flexible = HStack { Text(String(repeating: "wide ", count: 400)).lineLimit(1) }
        XCTAssertLessThanOrEqual(requiredWidth(flexible), Self.width + 0.5)
    }

    func testWorktreesToolbarAndStatusToggle() {
        let consent = GitHubConsentModel(isOn: { true }, store: .memory(), apply: { _ in })
        let model = WorktreeManagerModel(settings: { AppSettings() }, consent: consent, makeInventory: { _ in nil })
        assertFits("worktrees toolbar", WorktreeManagerView(model: model).toolbar)
        assertFits("worktrees toggle", GitHubCLIToggle(consent: consent))
    }

    func testAIToolsAndBuildCachesFilterRow() {
        let table = ItemTableView(rows: [], tierCounts: [.safe: 12, .review: 3, .keep: 1], query: .constant(ItemQuery()),
                                  inspectedID: .constant(nil), selection: SelectionModel(), scopeName: "Build caches")
        assertFits("item table filter row", table.filterRow)
    }

    func testLargeOldFilterMenus() async {
        let index = DiskIndexModel(makeIndexer: { throw DiskIndexUnavailable() }, fullDiskAccess: { false })
        let model = LargeOldModel(index: index, scanner: { _ in LargeOldFix.report() }, now: { LargeOldFix.now })
        let view = LargeOldView(model: model, coordinator: CleanupCoordinator(holder: CleanupEngineHolder()))
        assertFits("large & old filters", view.filterBar)
    }

    func testSidebarToolNamesAndSymbols() {
        defer { L10n.apply(.en) }
        L10n.apply(.en)
        XCTAssertEqual(ToolID(rawValue: "dev-caches").uiName, "Dev caches")
        XCTAssertEqual(ToolID(rawValue: "build-caches").uiName, "Build caches")
        let symbols = Set(["claude-code", "docker", "git", "gemini", "ollama", "files"].map { ToolID(rawValue: $0).uiSymbol })
        XCTAssertGreaterThan(symbols.count, 3, "tools must not all share one icon")
        L10n.apply(.vi)
        XCTAssertEqual(ToolID(rawValue: "dev-caches").uiName, "Cache dev")
        L10n.apply(.en)
        XCTAssertEqual(Formatting.bytes(0), "0 kB")
        XCTAssertEqual(MonitorFormatting.zeroBytes, "0 kB")
    }
}
