import AppKit
import DiskKeeperCore
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class WindowLayoutTests: XCTestCase {
    private let narrow: CGFloat = 1000
    private let wide: CGFloat = 1440

    // MARK: Width arithmetic

    func testColumnWidthsFit() {
        let dividers: CGFloat = 2
        XCTAssertLessThanOrEqual(WindowLayout.sidebarMaxWidth + WindowLayout.detailMinWidth + dividers, WindowLayout.windowMinWidth)
        XCTAssertLessThanOrEqual(WindowLayout.sidebarMaxWidth + WindowLayout.detailMinWidth + WindowLayout.inspectorMaxWidth + dividers,
                                 WindowLayout.dockedInspectorMinWidth)
        XCTAssertLessThanOrEqual(WindowLayout.inspectorIdealWidth, WindowLayout.detailMinWidth, "the overlay fits the detail column")
        XCTAssertGreaterThan(WindowLayout.dockedInspectorMinWidth, WindowLayout.measuredDockedSplitWidth)
    }

    // MARK: Panes

    func testNarrowWindowOnlyEverOverlaysTheInspector() {
        let p = WindowPanes()
        p.windowResized(to: narrow)
        XCTAssertFalse(p.inspectorShown, "closed until asked for")
        p.setInspector(true)
        XCTAssertTrue(p.overlayInspectorShown)
        XCTAssertFalse(p.dockedInspectorShown)
        p.setInspector(false)
        XCTAssertFalse(p.inspectorShown)
    }

    func testDefaultAndLaptopWidthsUseTheOverlay() {
        for width: CGFloat in [1024, 1200, 1280, 1368] {
            let p = WindowPanes()
            p.windowResized(to: width)
            XCTAssertTrue(p.isNarrow, "\(width)")
        }
        let p = WindowPanes()
        p.windowResized(to: WindowLayout.dockedInspectorMinWidth)
        XCTAssertTrue(p.dockedInspectorShown)
    }

    func testInspectorFollowsTheWindowWidth() {
        let p = WindowPanes()
        p.windowResized(to: wide)
        XCTAssertTrue(p.dockedInspectorShown)
        p.windowResized(to: narrow)
        XCTAssertFalse(p.inspectorShown)
        p.setInspector(true)
        p.windowResized(to: wide)
        XCTAssertTrue(p.dockedInspectorShown)
        XCTAssertFalse(p.overlayInspectorShown)
        p.setInspector(false)
        p.windowResized(to: narrow)
        XCTAssertFalse(p.inspectorShown, "the overlay does not survive a trip through wide")
        p.windowResized(to: wide)
        XCTAssertFalse(p.dockedInspectorShown, "a column the user closed stays closed")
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

    /// The reported failures: turning the inspector on crashed (Cleanup History at 1000 pt) or left the content wider
    /// than the window, clipped on both sides (1000–1280 pt). Those widths use the overlay. An AppKit constraint-loop
    /// exception takes the test process down; the frame checks catch clipping (the window itself does not grow when
    /// content overflows it).
    func testContentAndOverlayInspectorStayInsideTheWindow() {
        defer { L10n.apply(.en) }
        for language in [AppLanguage.en, .vi] {
            L10n.apply(language)
            for width: CGFloat in [1000, 1024, 1200, 1280] {
                withWindow(width: width) { window, panes, models in
                    for module in [ModuleID.history, .worktrees, .aiTools, .overview] {
                        models.suite.navigation.selection = SidebarSelection(module: module)
                        spin()
                        for shown in [true, false, true] {
                            panes.setInspector(shown)
                            spin()
                            window.layoutIfNeeded()
                            check(window, panes, width: width, shown: shown, "\(language) \(module) \(width) inspector=\(shown)")
                        }
                    }
                }
            }
        }
    }

    /// Only the mode is asserted here. The docked column is the system's: in the macOS 15 CI test host it does not
    /// finish sliding in, so its frame is checked by hand.
    func testWideWindowUsesTheDockedColumn() throws {
        // A window cannot be wider than the screen it opens on (small CI displays clamp it), so the width under test
        // would silently be a narrower one.
        let screenWidth = NSScreen.main?.visibleFrame.width ?? 0
        try XCTSkipIf(screenWidth < 1440, "the screen (\(screenWidth) pt) is narrower than the widths under test")
        for width: CGFloat in [1400, 1440] {
            withWindow(width: width) { _, panes, _ in
                XCTAssertFalse(panes.isNarrow, "\(width)")
                XCTAssertFalse(panes.overlayInspectorShown, "\(width)")
            }
        }
    }

    private func withWindow(width: CGFloat, _ body: (NSWindow, WindowPanes, AppModels) -> Void) {
        let env = environment()
        env.settings.setOnboardingCompleted(true)   // no sheet over the window
        let models = AppModels(env: env)
        let panes = WindowPanes()
        let size = CGSize(width: width, height: 640)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: RootView(models: models, panes: panes))
        window.orderFrontRegardless()
        spin()
        window.setContentSize(size)   // after the app's fit-to-screen pass, which may shrink it on a small CI display
        spin()
        defer { window.close() }
        XCTAssertEqual(window.frame.width, width, accuracy: 0.5, "this width is not being tested")
        body(window, panes, models)
    }

    private func check(_ window: NSWindow, _ panes: WindowPanes, width: CGFloat, shown: Bool, _ what: String) {
        XCTAssertLessThanOrEqual(window.frame.width, width + 0.5, "window grew: \(what)")
        XCTAssertFalse(panes.dockedInspectorShown, what)
        XCTAssertEqual(panes.overlayInspectorShown, shown, what)
        guard let content = frame(panes.contentProbe, in: window) else { return XCTFail("no content frame: \(what)") }
        XCTAssertGreaterThan(content.width, 400, what)
        XCTAssertGreaterThanOrEqual(content.minX, -0.5, "clipped on the left: \(what) \(content)")
        XCTAssertLessThanOrEqual(content.maxX, width + 0.5, "clipped on the right: \(what) \(content)")
        guard shown else { return }
        guard let inspector = frame(panes.inspectorProbe, in: window) else { return XCTFail("no inspector frame: \(what)") }
        XCTAssertGreaterThan(inspector.width, 200, what)
        XCTAssertGreaterThanOrEqual(inspector.minX, content.minX - 0.5, "\(what) \(inspector)")
        XCTAssertLessThanOrEqual(inspector.maxX, width + 0.5, "inspector clipped: \(what) \(inspector)")
    }

    /// `view`'s frame in the window's coordinates, nil unless it is in that window.
    private func frame(_ view: NSView?, in window: NSWindow) -> CGRect? {
        guard let view, view.window === window else { return nil }
        return view.convert(view.bounds, to: nil)
    }
}
