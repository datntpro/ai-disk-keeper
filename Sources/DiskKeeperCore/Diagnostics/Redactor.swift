import Foundation
import SystemConfiguration

/// Removes who the user is from text before anything is written: user name, full name, computer and host names,
/// the home folder and external volume names. Applied to every string of a payload before it is stored.
public struct Redactor: Sendable {
    public struct Identity: Sendable, Equatable {
        public var userName: String
        public var fullName: String
        /// Host name, computer name and local host name, with and without `.local`.
        public var hostNames: [String]
        public var home: String

        public init(userName: String, fullName: String, hostNames: [String], home: String) {
            self.userName = userName
            self.fullName = fullName
            self.hostNames = hostNames
            self.home = home
        }

        /// The current user and machine.
        public static func current(home: String = NSHomeDirectory()) -> Identity {
            // Only local lookups: the Foundation host object's name list resolves over the network and can block for ~5 s.
            let hosts = [ProcessInfo.processInfo.hostName,
                         SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "",
                         SCDynamicStoreCopyLocalHostName(nil) as String? ?? ""]
            return Identity(userName: NSUserName(), fullName: NSFullUserName(), hostNames: hosts, home: home)
        }
    }

    private static let mark = "\u{E000}"
    private let names: [String]
    private let home: String

    public init(_ identity: Identity) {
        var all: [String] = [identity.userName, identity.fullName]
        for h in identity.hostNames {
            all.append(h)
            for suffix in [".local", ".lan", ".home"] where h.lowercased().hasSuffix(suffix) {
                all.append(String(h.dropLast(suffix.count)))
            }
        }
        var seen = Set<String>()
        names = all.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.count > $1.count }
        home = identity.home.count > 1 ? identity.home : ""
    }

    public func redact(_ text: String) -> String {
        var s = text
        if !home.isEmpty {
            s = Self.replace(s, pattern: NSRegularExpression.escapedPattern(for: home) + "(?=/|$|[^\\p{L}\\p{N}_.\\-])", with: "~")
        }
        for name in names {
            if name.count >= 4 {
                s = s.replacingOccurrences(of: name, with: Self.mark, options: .caseInsensitive)
            } else {
                // A very short name (2-3 letters) is only matched as a whole word, so ordinary words survive.
                s = Self.replace(s, pattern: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}])",
                                 with: Self.mark)
            }
        }
        s = Self.replace(s, pattern: "/Users/[^/\\s\"']+", with: "~")
        s = Self.replace(s, pattern: "/Volumes/[^/\\n\"]+", with: "/Volumes/<vol>")
        return s.replacingOccurrences(of: Self.mark, with: "<redacted>")
    }

    public func redact(_ json: DiagnosticJSON) -> DiagnosticJSON { json.mapStrings(redact) }

    private static func replace(_ s: String, pattern: String, with template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s),
                                           withTemplate: NSRegularExpression.escapedTemplate(for: template))
    }
}
