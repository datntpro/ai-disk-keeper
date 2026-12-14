import DiskKeeperCore
import Foundation

/// Scanner-owned wording for items that have no rule behind them (virtual items). Each tool scanner adds one line
/// to `providers`; `RuleTexts` asks here first.
enum ScannerTexts {
    struct Text { var name: String?; var explanation: String? }
    static let providers: [@Sendable (ScanItem) -> Text?] = [
        { DockerTexts.text(for: $0) },
        { DevToolsTexts.text(for: $0) },
        { BuildCachesTexts.text(for: $0) },
        { ModelWeightsTexts.text(for: $0) },
        { CodexTexts.text(for: $0) },
        { AppTexts.text(for: $0) },
    ]

    static func text(for item: ScanItem) -> Text? {
        for p in providers { if let t = p(item) { return t } }
        return nil
    }
}
