import AppKit
@testable import DiskKeeperCore
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

/// W6: toolbars, headers and lists must lay out inside the narrowest detail pane
/// (`WindowLayout.detailMinWidth`) in en and the longer vi strings. A view that demands more width than it is offered is what clipped labels and buttons.
@MainActor
final class NarrowWidthRenderTests: XCTestCase {
    private static let width = WindowLayout.detailMinWidth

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
        // The segmented filter keeps its natural width (see `filterPicker`), so it alone must fit too.
        assertFits("worktrees filter", WorktreeManagerView(model: model).filterPicker.padding(.horizontal, ADKTheme.Spacing.lg))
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

    func testWindowFitsA1024PointScreen() {
        XCTAssertLessThanOrEqual(WindowLayout.windowMinWidth, 1024)
        let dividers: CGFloat = 2
        XCTAssertLessThanOrEqual(WindowLayout.sidebarMinWidth + WindowLayout.detailMinWidth + WindowLayout.inspectorMinWidth + dividers,
                                 WindowLayout.windowMinWidth)
        XCTAssertLessThan(WindowLayout.historyListMinWidth + WindowLayout.historyDetailMinWidth, WindowLayout.detailMinWidth)
        XCTAssertLessThan(WindowLayout.uninstallListMinWidth + WindowLayout.uninstallDetailMinWidth, WindowLayout.detailMinWidth)
    }

    func testHistoryHeader() {
        let model = HistoryModel(logURL: URL(fileURLWithPath: "/nonexistent/audit.jsonl"), home: "/Users/t")
        let view = HistoryView(model: model, coordinator: CleanupCoordinator(holder: CleanupEngineHolder()))
        assertFits("history header", view.header)
    }

    // MARK: Disk activity

    private let worktree = WorktreeRef(root: "/Users/t/orca/workspaces/a-rather-long-repository-name/feature",
                                       repoRoot: "/Users/t/repo", isLinkedWorktree: true)

    private func processes(_ n: Int) -> [HostProcessIO] {
        (0..<n).map {
            HostProcessIO(pid: pid_t(100 + $0), startID: 1, name: "a-very-long-process-name-\($0)", kind: .python, agent: .claude,
                          worktree: worktree, readBytesPerSec: 999_000_000, writeBytesPerSec: 1_800_000_000,
                          totalBytesWritten: 999_900_000_000)
        }
    }

    private func size(_ view: some View) -> CGSize {
        let host = NSHostingController(rootView: view)
        return host.sizeThatFits(in: CGSize(width: Self.width - 2 * ADKTheme.Spacing.lg, height: 10_000))
    }

    func testDiskActivityListsFitTheNarrowPane() {
        let offered = Self.width - 2 * ADKTheme.Spacing.lg
        for language in [AppLanguage.en, .vi] {
            L10n.apply(language)
            defer { L10n.apply(.en) }
            let io = WorktreeIO(worktree: worktree, readBytesPerSec: 5, writeBytesPerSec: 5, processCount: 3, agents: [.claude, .codex])
            XCTAssertLessThanOrEqual(size(WorktreeIOList(rows: [io])).width, offered + 0.5, "worktrees \(language)")
            let agent = AgentIO(kind: .claude, readBytesPerSec: 5, writeBytesPerSec: 5, processCount: 3)
            XCTAssertLessThanOrEqual(size(AgentIOList(rows: [agent])).width, offered + 0.5, "agents \(language)")
            XCTAssertLessThanOrEqual(size(ProcessIOList(rows: processes(3))).width, offered + 0.5, "processes \(language)")
        }
    }

    /// Every row is laid out: the list grows with its content instead of being cut at a guessed table height.
    func testDiskActivityProcessListGrowsWithEveryRow() {
        let one = size(ProcessIOList(rows: processes(1))).height
        let two = size(ProcessIOList(rows: processes(2))).height
        let many = size(ProcessIOList(rows: processes(30))).height
        let row = two - one
        XCTAssertGreaterThanOrEqual(row, 16)
        XCTAssertEqual(many, one + 29 * row, accuracy: 29)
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
