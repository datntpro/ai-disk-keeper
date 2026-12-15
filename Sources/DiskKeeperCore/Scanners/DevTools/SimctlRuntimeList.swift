import Foundation

/// One installed simulator runtime from `simctl runtime list -j`.
public struct SimctlRuntime: Sendable, Hashable {
    /// The uppercase UUID `simctl runtime delete` takes.
    public let identifier: String
    /// For example `com.apple.CoreSimulator.SimRuntime.iOS-17-5`; matches `SimctlDevice.runtimeID`.
    public let runtimeIdentifier: String
    public let platformIdentifier: String
    public let version: String
    public let build: String
    public let sizeBytes: Int64
    public let kind: String
    public let deletable: Bool
    /// `Ready`, `Deleting`, ... as `simctl` reports it; empty when absent.
    public let state: String

    public var isReady: Bool { state.lowercased() == "ready" }
    public var isDeleting: Bool { state.lowercased() == "deleting" }

    /// "iOS", "watchOS", "tvOS", "visionOS"; the raw platform id's last part otherwise.
    public var platformName: String {
        let last = platformIdentifier.split(separator: ".").last.map(String.init) ?? platformIdentifier
        switch last {
        case "iphonesimulator": return "iOS"
        case "watchsimulator": return "watchOS"
        case "appletvsimulator": return "tvOS"
        case "xrsimulator": return "visionOS"
        default: return last
        }
    }

    /// "iOS 17.5 (21F79)".
    public var displayName: String {
        build.isEmpty ? "\(platformName) \(version)" : "\(platformName) \(version) (\(build))"
    }
}

/// Pure decoding of `simctl runtime list -j`: a dictionary keyed by runtime UUID. Lenient per record (a record
/// missing a required key is skipped); a document that is not a dictionary is an error.
public enum SimctlRuntimeList {
    public enum ParseError: Error, Sendable, Hashable { case notJSON }

    public static func parse(_ data: Data) throws -> [SimctlRuntime] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ParseError.notJSON }
        var out: [SimctlRuntime] = []
        for key in root.keys.sorted() {
            guard let r = root[key] as? [String: Any] else { continue }
            let id = (r["identifier"] as? String) ?? key
            guard let runtimeID = r["runtimeIdentifier"] as? String, let platform = r["platformIdentifier"] as? String,
                  let version = r["version"] as? String else { continue }
            let size: Int64
            if let n = r["sizeBytes"] as? NSNumber, n.int64Value >= 0 { size = n.int64Value } else { size = 0 }
            out.append(SimctlRuntime(identifier: id, runtimeIdentifier: runtimeID, platformIdentifier: platform,
                                     version: version, build: r["build"] as? String ?? "", sizeBytes: size,
                                     kind: r["kind"] as? String ?? "", deletable: r["deletable"] as? Bool ?? false,
                                     state: r["state"] as? String ?? ""))
        }
        return out
    }
}
