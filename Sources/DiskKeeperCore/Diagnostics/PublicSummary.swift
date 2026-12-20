import Foundation

/// The text for a public GitHub issue. Built from the summary only, never from the raw report, and it carries no
/// file path of any kind: every token that looks like one (starts with `/`, `~` or `file:`, or contains `/`) is
/// replaced, volume names go with them, and a message that held a path is cut at the first one.
public struct PublicSummary: Sendable, Equatable {
    public struct Labels: Sendable {
        public var app = "App", macOS = "macOS", kind = "Kind", reason = "Reason", message = "Message"
        public var topFrames = "Top frames", crash = "Crash", hang = "Hang", pathRemoved = "[path removed]"
        public var truncated = "…(truncated)", seconds = "s"
        public init() {}
    }

    public static let pathRemoved = "[path removed]"
    /// The whole URL stays below this (browsers and GitHub refuse far longer ones).
    public static let maxURLLength = 8000
    /// The title is cut to this many characters (it is also at most ~2.4 KB once percent-encoded).
    public static let maxTitleLength = 200
    public static let repoIssuesURL = "https://github.com/datntpro/ai-disk-keeper/issues/new"

    public let title: String
    public let body: String

    public init(report: DiagnosticReport, labels: Labels = Labels(), dateFormat: (Date) -> String = PublicSummary.isoDay) {
        let s = report.summary
        let marker = labels.pathRemoved
        let kindName = report.kind == .crash ? labels.crash : labels.hang
        var duration = ""
        if let h = s.hangSeconds { duration = String(format: "%.1f %@", h, labels.seconds) }
        let os = Self.stripPlatform(report.osVersion)
        var lines = ["\(labels.app): AI Disk Keeper \(Self.scrub(report.appVersion, marker))"]
        lines.append("\(labels.macOS): " + ([Self.scrub(os, marker), Self.scrub(s.deviceType ?? "", marker)].filter { !$0.isEmpty }.joined(separator: " · ")))
        lines.append("\(labels.kind): \(kindName)" + (duration.isEmpty ? "" : " · \(duration)") + " · \(dateFormat(report.date))")
        if let r = s.reason, !r.isEmpty { lines.append("\(labels.reason): \(Self.scrub(r, marker))") }
        if let m = s.message, !m.isEmpty { lines.append("\(labels.message): \(Self.scrubMessage(m, marker))") }
        if !s.topFrames.isEmpty {
            lines.append("\(labels.topFrames):")
            lines.append(contentsOf: s.topFrames.map { "  " + Self.scrub($0, marker) })
        }
        body = lines.joined(separator: "\n")

        var head = report.kind == .crash ? "Crash" : "Hang"
        if let r = s.reason, let type = r.split(separator: " ").first { head += ": \(type)" }
        else if !duration.isEmpty { head += ": \(duration)" }
        if let frame = s.topFrames.first, let name = Self.symbol(of: frame) { head += " in \(name)" }
        let version = report.appVersion.isEmpty ? "" : " (\(report.appVersion.split(separator: " ").first.map(String.init) ?? report.appVersion))"
        var t = Self.scrub(head + version, marker)
        if t.count > Self.maxTitleLength { t = String(t.prefix(Self.maxTitleLength - 1)) + "…" }
        title = t   // short enough that title + body stay under `maxURLLength` once encoded
    }

    /// `https://github.com/…/issues/new?title=…&body=…`, percent-encoded, with the body cut to keep it short enough.
    public func issueURL(truncatedMarker: String = "…(truncated)") -> URL {
        var text = body
        func make(_ b: String) -> String {
            "\(Self.repoIssuesURL)?title=\(Self.encode(title))&body=\(Self.encode(b))"
        }
        if make(text).utf8.count > Self.maxURLLength {
            var chars = Array(text)
            while !chars.isEmpty {
                chars.removeLast(max(1, chars.count / 20))
                text = String(chars) + "\n" + truncatedMarker
                if make(text).utf8.count <= Self.maxURLLength { break }
            }
        }
        return URL(string: make(text)) ?? URL(string: Self.repoIssuesURL)!
    }

    /// The body exactly as `issueURL` sends it (after truncation), for the preview.
    public func sentBody(truncatedMarker: String = "…(truncated)") -> String {
        let url = issueURL(truncatedMarker: truncatedMarker)
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return body }
        return items.first { $0.name == "body" }?.value ?? body
    }

    public static func isoDay(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static func looksLikePath(_ token: Substring) -> Bool {
        func check(_ t: String) -> Bool {
            t.contains("/") || t.contains("\\") || t.hasPrefix("~") || t.lowercased().hasPrefix("file:")
                || t.lowercased().contains("file://")
        }
        if check(String(token)) { return true }
        // Percent-encoded paths ("%2FUsers%2Fbob%2Fx"): decode (up to twice) and look again.
        var t = String(token)
        for _ in 0..<2 {
            guard t.contains("%"), let d = t.removingPercentEncoding, d != t else { break }
            if check(d) { return true }
            t = d
        }
        return false
    }

    /// File and folder names in NSError messages come quoted ("The file “x.pdf” couldn’t be opened."): the quoted text is
    /// replaced by the marker, whatever it holds.
    private static let quoted: [NSRegularExpression] = [
        "“[^”]*”", "„[^“”]*[“”]", "‘[^’]*’", "«[^»]*»", "「[^」]*」", "\"[^\"]*\"",
        "(?<![\\p{L}\\p{N}])'[^']*'(?![\\p{L}\\p{N}])",
    ].map { try! NSRegularExpression(pattern: $0) }

    static func stripQuoted(_ text: String, _ marker: String) -> String {
        var s = text
        for re in quoted {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: NSRegularExpression.escapedTemplate(for: marker))
        }
        return s
    }

    /// Replaces each path-like token. Words are kept, line breaks become spaces.
    static func scrub(_ text: String, _ marker: String) -> String {
        let flat = String(stripQuoted(text, marker).map { $0.isNewline || $0 == "\t" ? " " : $0 })
        return flat.split(separator: " ", omittingEmptySubsequences: false).map { looksLikePath($0) ? marker : String($0) }.joined(separator: " ")
    }

    /// Keeps only the text before the first path, then the marker (a path may hold spaces, so what follows is dropped).
    static func scrubMessage(_ text: String, _ marker: String) -> String {
        var kept: [String] = []
        for token in stripQuoted(text, marker).split(whereSeparator: { $0.isWhitespace }) {
            if looksLikePath(token) { kept.append(marker); return kept.joined(separator: " ") }
            kept.append(String(token))
        }
        return kept.joined(separator: " ")
    }

    private static func stripPlatform(_ os: String) -> String {
        os.hasPrefix("macOS ") ? String(os.dropFirst(6)) : os
    }

    /// "DiskKeeperCore  ScanEngine.measure(_:) + 212" -> "ScanEngine.measure".
    private static func symbol(of frame: String) -> String? {
        let parts = frame.components(separatedBy: "  ")
        guard parts.count >= 2 else { return nil }
        var sym = parts[1]
        if let range = sym.range(of: " + ", options: .backwards) { sym = String(sym[..<range.lowerBound]) }
        if let paren = sym.firstIndex(of: "(") { sym = String(sym[..<paren]) }
        sym = sym.trimmingCharacters(in: .whitespaces)
        return sym.isEmpty || sym.hasPrefix("+") ? nil : sym
    }
}
