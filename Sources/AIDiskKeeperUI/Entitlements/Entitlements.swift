public enum FeatureAccess: Equatable, Sendable {
    case included            // free tier
    case proFreeDuringBeta   // Pro feature, usable, labelled
    case locked              // reserved for later; never returned in v1
}

public protocol EntitlementProvider: Sendable {
    func access(_ feature: ProFeature) -> FeatureAccess
}

/// v1 public beta: every Pro feature is usable and labelled. No license code, no network.
public struct PublicBetaEntitlements: EntitlementProvider {
    public init() {}
    public func access(_ feature: ProFeature) -> FeatureAccess { .proFreeDuringBeta }
}

/// The single seam. Licensing later replaces `provider`; call sites never change.
/// Never consult this from deletion-safety code (see `EntitlementLintTests`).
@MainActor public enum Entitlements {
    public static var provider: any EntitlementProvider = PublicBetaEntitlements()
    public static func access(_ f: ProFeature) -> FeatureAccess { provider.access(f) }
    public static func isUsable(_ f: ProFeature) -> Bool { access(f) != .locked }
}
