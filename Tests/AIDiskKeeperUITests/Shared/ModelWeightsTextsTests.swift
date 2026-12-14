import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

final class ModelWeightsTextsTests: XCTestCase {
    private func model(size: Int64) -> ScanItem {
        ItemFixtures.item("Org/Name", tool: .huggingFace, category: .modelWeights, size: size, ruleID: ModelWeightsScanner.RuleID.huggingFace)
    }

    func testEnglishMatchesTheScannerAndViIsTranslated() {
        let item = model(size: 4_000_000_000)
        let en = L10n.withLanguage(.en) { item.uiExplanation() }
        XCTAssertEqual(en, ModelWeightsScanner.explanation(bytes: 4_000_000_000))
        XCTAssertEqual(en, "Model file; re-downloadable, ~6 min to fetch")
        let vi = L10n.withLanguage(.vi) { item.uiExplanation() }
        XCTAssertNotEqual(vi, en)
        XCTAssertTrue(vi.contains("6"))
    }

    func testOtherRulesAreNotClaimed() {
        let other = ItemFixtures.item("x", tool: .docker, category: .docker, size: 1, ruleID: "tool.docker.buildcache")
        XCTAssertNil(ModelWeightsTexts.text(for: other))
    }

    func testLegacyCacheNameIsLocalized() {
        let item = ItemFixtures.item(ModelWeightsScanner.huggingFaceLegacyName, tool: .huggingFace, category: .modelWeights,
                                     ruleID: ModelWeightsScanner.RuleID.huggingFaceLegacy)
        XCTAssertEqual(L10n.withLanguage(.en) { item.uiDisplayName() }, "transformers (legacy cache)")
        XCTAssertEqual(L10n.withLanguage(.vi) { item.uiDisplayName() }, "transformers (bộ nhớ đệm cũ)")
        let repo = ItemFixtures.item("Org/Name", tool: .huggingFace, category: .modelWeights, ruleID: ModelWeightsScanner.RuleID.huggingFace)
        XCTAssertEqual(L10n.withLanguage(.vi) { repo.uiDisplayName() }, "Org/Name")
    }
}
