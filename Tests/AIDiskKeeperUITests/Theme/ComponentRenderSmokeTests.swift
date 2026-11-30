import DiskKeeperCore
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class ComponentRenderSmokeTests: XCTestCase {
    private let segments = StrataLayer.allCases.enumerated().map {
        StrataSegment(id: "\($0.offset)", layer: $0.element, bytes: Int64(10 - $0.offset) * 1_000_000, label: $0.element.title)
    }

    private let tierBytes: [RiskTier: Int64] = [.safe: 5_000_000, .review: 3_000_000, .keep: 2_000_000]

    private var inspector: some View {
        InspectorPanel(title: "node_modules", path: "/Users/x/proj/node_modules", size: 1_500_000_000) {
            Text(verbatim: "note")
        } details: {
            InspectorKeyValueRow(label: "Kind", value: "Folder")
        } actions: {
            Button(String("Reveal")) {}
        }
    }

    private var shell: some View {
        ReviewSheetShell(title: "Clean 5 MB?",
                         summary: [.init(title: "Will move", value: "3 items"), .init(title: "Frees", value: "5 MB"), .init(title: "Skipped", value: "0 items", muted: true)],
                         scrolls: false) {
            Text(verbatim: "rows")
        } footer: {
            Button(String("Cancel")) {}
        }
    }

    private func components() -> [(String, AnyView)] {
        [
            ("TierBadge", AnyView(HStack { ForEach(RiskTier.allCases, id: \.self) { TierBadge(tier: $0) }; TierBadge(tier: .safe, compact: true) })),
            ("StatusPill", AnyView(HStack { ForEach(StatusPill.Kind.allCases, id: \.self) { StatusPill(kind: $0) } })),
            ("StrataBar", AnyView(StrataBar(segments: segments, total: 100_000_000, free: 20_000_000).frame(width: 400))),
            ("ModuleTile", AnyView(ModuleTile(symbol: "map", title: "Disk Map", bytes: 9_000_000_000, tierSplit: [.safe: 3, .review: 4, .keep: 2], badge: "New") {}.frame(width: 240))),
            ("SizeText", AnyView(VStack { SizeText(1_234_567); SizeText(1_234_567, qualifier: .upTo); SizeText(1_234_567, qualifier: .estimate) })),
            ("PathText", AnyView(PathText("/Users/x/Library/Caches/very/long/path").frame(width: 160))),
            ("StateView", AnyView(StateView(kind: .progress(0.4), symbol: "magnifyingglass", title: "t", message: "m", actions: [StateAction(title: "Go") {}]).frame(width: 300, height: 200))),
            ("SelectionActionBar", AnyView(SelectionActionBar(bytes: 5, countLabel: "2 items", hint: "hint", primaryTitle: "Clean", count: 2) {}.frame(width: 500))),
            ("LegendChip", AnyView(LegendChip(color: .adkAccent, label: "Label"))),
            ("HatchPattern", AnyView(HatchPattern().stroke(.adkLine).frame(width: 100, height: 40))),
            ("SectionCard", AnyView(SectionCard { Text(verbatim: "card") })),
            ("SectionCard.raised", AnyView(SectionCard(elevation: .raised) { Text(verbatim: "card") })),
            ("SectionCard.overlay", AnyView(SectionCard(elevation: .overlay) { Text(verbatim: "card") })),
            ("TierSplitBar", AnyView(TierSplitBar(split: [.safe: 3, .review: 4, .keep: 2]).frame(width: 200))),
            ("HeroNumberText", AnyView(HeroNumberText("12.3 GB"))),
            ("ModuleTile.caption", AnyView(ModuleTile(symbol: "map", title: "Disk Map", bytes: 9_000_000_000, caption: "Where your space goes") {}.frame(width: 240))),
            ("TierRibbon", AnyView(TierRibbon(tierBytes: tierBytes, actionTitles: [.safe: "Clean", .review: "Review", .keep: "Ignored"]).frame(width: 520))),
            ("CapacityCard", AnyView(CapacityCard(volumeName: "Macintosh HD", total: 100_000_000, free: 20_000_000, layerSegments: segments, tierBytes: tierBytes).frame(width: 560))),
            ("ListRowWithBar", AnyView(ListRowWithBar(title: "Claude Code", subtitle: "12 projects", total: 9_000_000_000, tierSplit: tierBytes).frame(width: 420))),
            ("InspectorPanel", AnyView(inspector.frame(width: 300))),
            ("ReviewSheetShell", AnyView(shell.frame(width: 640, height: 400))),
        ]
    }

    func testEveryComponentRendersInEveryMode() {
        for (name, view) in components() {
            for (scheme, increased) in [(ColorScheme.light, false), (.dark, false), (.light, true)] {
                let r = ImageRenderer(content: view
                    .environment(\.colorScheme, scheme)
                    .environment(\.adkIncreasedContrast, increased)
                    .padding())
                guard let img = r.cgImage else { XCTFail("\(name) \(scheme) hc=\(increased) did not render"); continue }
                XCTAssertGreaterThan(img.width, 0, name)
                XCTAssertGreaterThan(img.height, 0, name)
            }
        }
    }

    /// The gallery under Increase Contrast renders (the snapshot the previews show).
    func testGalleryRendersWithIncreasedContrast() {
        let r = ImageRenderer(content: StrataGallery().environment(\.adkIncreasedContrast, true).frame(width: 720, height: 900))
        XCTAssertNotNil(r.cgImage)
    }

    private func size(_ view: some View, dynamicType: DynamicTypeSize = .large) -> CGSize {
        let r = ImageRenderer(content: view.environment(\.dynamicTypeSize, dynamicType).fixedSize(horizontal: false, vertical: true))
        return r.cgImage.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
    }

    /// TierRibbon: Keep is optional, never has an action, and stacks (taller) at accessibility text sizes.
    func testTierRibbonInvariants() {
        XCTAssertEqual(TierRibbon.visibleTiers(showKeep: true), [.safe, .review, .keep])
        XCTAssertEqual(TierRibbon.visibleTiers(showKeep: false), [.safe, .review])
        let titles: [RiskTier: String] = [.safe: "Clean", .review: "Review", .keep: "Nope"]
        XCTAssertEqual(TierRibbon.actionTitle(for: .safe, in: titles), "Clean")
        XCTAssertNil(TierRibbon.actionTitle(for: .keep, in: titles))
        XCTAssertFalse(TierRibbon.stacksVertically(.xxxLarge))
        XCTAssertTrue(TierRibbon.stacksVertically(.accessibility3))
        let ribbon = TierRibbon(tierBytes: tierBytes).frame(width: 520)
        XCTAssertGreaterThan(size(ribbon, dynamicType: .accessibility3).height, size(ribbon).height)
        let noKeep = TierRibbon(tierBytes: tierBytes, showKeep: false).frame(width: 520)
        XCTAssertGreaterThan(size(ribbon, dynamicType: .accessibility3).height, size(noKeep, dynamicType: .accessibility3).height)
    }

    /// An empty / zero input still lays out (no NaN, no crash).
    func testComponentsRenderWithEmptyData() {
        for view in [AnyView(TierRibbon(tierBytes: [:])),
                     AnyView(CapacityCard(volumeName: "", total: 0, free: 0, layerSegments: [], tierBytes: [:])),
                     AnyView(ListRowWithBar(title: "x", total: 0))] {
            XCTAssertNotNil(ImageRenderer(content: view.frame(width: 400)).cgImage)
        }
    }

    /// ModuleTile with a caption is taller than without; the existing call shape still works.
    func testModuleTileCaptionAddsHeight() {
        let plain = ModuleTile(symbol: "map", title: "Disk Map", bytes: 1) {}.frame(width: 240)
        let captioned = ModuleTile(symbol: "map", title: "Disk Map", bytes: 1, caption: "Where your space goes") {}.frame(width: 240)
        XCTAssertGreaterThan(size(captioned).height, size(plain).height)
    }

    /// ReviewSheetShell: the dry-run banner is optional and adds height when shown.
    func testReviewSheetShellGrowsWithDryRunBanner() {
        func shell(_ banner: Bool) -> some View {
            ReviewSheetShell(title: "T", dryRunBanner: banner, summary: [.init(title: "a", value: "b")], scrolls: false) { Text(verbatim: "r") } footer: { Text(verbatim: "f") }
                .frame(width: 600)
        }
        XCTAssertGreaterThan(size(shell(true)).height, size(shell(false)).height)
    }
}
