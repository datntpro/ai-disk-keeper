import DiskKeeperCore
import Foundation

/// Wording for the model-weights items (a code scanner, so not in the rule JSON). The minutes are recomputed from
/// the item's size with the scanner's own formula, so the English text and the translation always agree.
enum ModelWeightsTexts: Sendable {
    nonisolated static func text(for item: ScanItem) -> ScannerTexts.Text? {
        guard item.ruleID.hasPrefix(ModelWeightsScanner.ruleIDPrefix) else { return nil }
        let name = item.ruleID == ModelWeightsScanner.RuleID.huggingFaceLegacy && item.displayName == ModelWeightsScanner.huggingFaceLegacyName
            ? loc("models.hf.legacyName", "transformers (legacy cache)") : nil
        return ScannerTexts.Text(name: name, explanation: explanation(minutes: ModelWeightsScanner.fetchMinutes(bytes: item.sizeAllocated)))
    }

    nonisolated static func explanation(minutes: Int) -> String {
        loc("models.explain", "Model file; re-downloadable, ~\(minutes) min to fetch")
    }
}
