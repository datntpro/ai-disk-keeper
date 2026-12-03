import AppKit
import DiskKeeperCore
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class WindowLayoutTests: XCTestCase {
    private let narrow: CGFloat = 1000
    private let wide: CGFloat = 1300

    // MARK: Width arithmetic

    func testEveryShownCombinationFits() {
        let dividers: CGFloat = 2
        // One side pane at its widest, in the narrowest window.
        XCTAssertLessThanOrEqual(WindowLayout.sidebarMaxWidth + WindowLayout.detailMinWidth + dividers, WindowLayout.windowMinWidth)
        XCTAssertLessThanOrEqual(WindowLayout.inspectorMaxWidth + WindowLayout.detailMinWidth + dividers, WindowLayout.windowMinWidth)
        // Both side panes at their widest, at the threshold.
        XCTAssertLessThanOrEqual(WindowLayout.sidebarMaxWidth + WindowLayout.detailMinWidth + WindowLayout.inspectorMaxWidth + dividers,
                                 WindowLayout.bothSidePanesMinWidth)
        XCTAssertLessThanOrEqual(WindowLayout.bothSidePanesMinWidth, WindowLayout.defaultWindowSize.width)
    }

    // MARK: Panes

    func testNarrowWindowNeverShowsBothSidePanes() {
        let p = WindowPanes()
        p.windowResized(to: narrow)
        XCTAssertTrue(p.sidebarShown)
        XCTAssertFalse(p.inspectorShown)
        p.setInspector(true)
        XCTAssertTrue(p.inspectorShown)
        XCTAssertFalse(p.sidebarShown)
        p.setSidebar(true)
        XCTAssertTrue(p.sidebarShown)
        XCTAssertFalse(p.inspectorShown)
        p.setInspector(true)
        p.setInspector(false)
        XCTAssertTrue(p.sidebarShown, "closing the inspector brings back the sidebar it displaced")
    }

    func testPanesFollowTheWindowWidth() {
        let p = WindowPanes()
        p.windowResized(to: wide)
        XCTAssertTrue(p.sidebarShown && p.inspectorShown)
        p.windowResized(to: narrow)
        XCTAssertTrue(p.sidebarShown)
        XCTAssertFalse(p.inspectorShown)
        p.windowResized(to: wide)
        XCTAssertTrue(p.sidebarShown && p.inspectorShown, "auto-hidden panes return")
        p.setInspector(false)
        p.windowResized(to: narrow)
        p.windowResized(to: wide)
        XCTAssertFalse(p.inspectorShown, "a pane the user closed stays closed")
        p.setSidebar(false)
        p.windowResized(to: narrow)
        p.windowResized(to: wide)
        XCTAssertFalse(p.sidebarShown, "a pane the user closed stays closed")
    }

    // MARK: Frame clamping

    func testDefaultSizeShrinksToTheScreen() {
        XCTAssertEqual(MainWindow.defaultSize(visible: CGSize(width: 1024, height: 668)), CGSize(width: 1024, height: 668))
        XCTAssertEqual(MainWindow.defaultSize(visible: CGSize(width: 2560, height: 1400)), WindowLayout.defaultWindowSize)
        XCTAssertEqual(MainWindow.defaultSize(visible: nil), WindowLayout.defaultWindowSize)
    }

    func testFrameIsClampedIntoTheVisibleScreen() {
        let visible = CGRect(x: 0, y: 70, width: 1024, height: 668)
        // The reported first launch: 1200 wide, centred, so x = -88.
        XCTAssertEqual(MainWindow.clamped(CGRect(x: -88, y: 40, width: 1200, height: 760), to: visible), visible)
        let inside = CGRect(x: 10, y: 80, width: 1000, height: 600)
        XCTAssertEqual(MainWindow.clamped(inside, to: visible), inside)
        XCTAssertEqual(MainWindow.clamped(CGRect(x: 500, y: 600, width: 1000, height: 600), to: visible),
                       CGRect(x: 24, y: 138, width: 1000, height: 600))
        // A second screen to the left has negative coordinates.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        XCTAssertEqual(MainWindow.clamped(CGRect(x: -2000, y: 0, width: 1200, height: 760), to: left).minX, -1920)
    }

    // MARK: Sidebar footer

    /// A footer that grew in vi (wrapped text) pushed the whole window content under the title bar.
    func testStorageGaugeHeightDoesNotDependOnLanguageOrWidth() async {
        let env = environment()
        let model = StorageModule.model(env: env, suite: SuiteModel(env: env))
        model.refresh()
        await model.settle()
        XCTAssertNotNil(model.freeBytes, "no volume reading, the gauge would be empty")
        defer { L10n.apply(.en) }
        var heights: [CGFloat] = []
        for language in [AppLanguage.en, .vi] {
            L10n.apply(language)
            for width in [400.0, WindowLayout.sidebarMinWidth, 60] {
                let host = NSHostingController(rootView: StorageGauge(model: model))
                heights.append(host.sizeThatFits(in: CGSize(width: width, height: 1000)).height)
            }
        }
        XCTAssertLessThanOrEqual((heights.max() ?? 0) - (heights.min() ?? 0), 4, "\(heights)")
    }

    // MARK: Real window

    private func environment() -> AppEnvironment {
        AppEnvironment(pathEnvironment: PathEnvironment(home: "/Users/tester", temporaryDirectory: "/tmp"),
                       makeScanEngine: { FakeScanEngine(.scripted([])) })
    }

    private func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }

    /// The reported crash: narrowest window, Cleanup History, inspector turned on. An AppKit constraint-loop
    /// exception takes the test process down, so surviving is the assertion; the size checks catch overflow.
    func testNarrowWindowSurvivesPaneTogglesOnEveryModuleInBothLanguages() {
        defer { L10n.apply(.en) }
        for language in [AppLanguage.en, .vi] {
            L10n.apply(language)
            let env = environment()
            env.settings.setOnboardingCompleted(true)   // no sheet over the window
            let models = AppModels(env: env)
            let panes = WindowPanes()
            let size = CGSize(width: WindowLayout.windowMinWidth, height: 680)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: RootView(models: models, panes: panes))
            window.setContentSize(size)
            window.orderFrontRegardless()
            spin()
            for module in [ModuleID.history, .worktrees, .overview] {
                models.suite.navigation.selection = SidebarSelection(module: module)
                spin()
                for shown in [true, false, true] {
                    panes.setInspector(shown)
                    spin()
                    window.layoutIfNeeded()
                    XCTAssertFalse(panes.sidebarShown && panes.inspectorShown, "\(language) \(module)")
                }
                panes.setSidebar(true)
                spin()
            }
            XCTAssertLessThanOrEqual(window.frame.width, size.width + 0.5, "\(language): content forced the window wider")
            window.close()
        }
    }
}
