import Foundation

/// What the app needs from Info.plist before it lets Sparkle run. Sparkle itself requires a valid EdDSA signature
/// on every update when `SUPublicEDKey` is set; this check makes the app refuse to start the updater at all with a
/// feed that is not HTTPS or with a key that is not a 32-byte Ed25519 public key (fail closed, never "unsigned").
struct UpdateConfiguration: Equatable {
    let feedURL: URL
    let publicKey: String

    enum Problem: Error, Equatable {
        case missingFeedURL, feedNotHTTPS, missingPublicKey, invalidPublicKey
    }

    static let feedURLKey = "SUFeedURL"
    static let publicKeyKey = "SUPublicEDKey"

    static func parse(_ info: [String: Any]?) -> Result<UpdateConfiguration, Problem> {
        guard let raw = (info?[feedURLKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let url = URL(string: raw) else { return .failure(.missingFeedURL) }
        guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return .failure(.feedNotHTTPS) }
        guard let key = (info?[publicKeyKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else { return .failure(.missingPublicKey) }
        guard let data = Data(base64Encoded: key), data.count == 32 else { return .failure(.invalidPublicKey) }
        return .success(UpdateConfiguration(feedURL: url, publicKey: key))
    }
}
