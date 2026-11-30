import Darwin
import Foundation

/// Compiled-in eligibility policy for agent session log compression (PLAN invariant 21).
/// Rules and user rules cannot opt in: only these five built-in session rule IDs are eligible.
public enum LogArchivePolicy {
    public static let allowlistedRuleIDs: Set<String> = [
        "claude-code.transcripts",
        "claude-code.legacy-transcripts",
        "codex.sessions",
        "codex.archived-sessions",
        "continue.sessions",
    ]

    public static func isAllowlistedRule(_ ruleID: String) -> Bool {
        allowlistedRuleIDs.contains(ruleID)
    }

    /// True if `item` can be compressed at all by rule, method, and file kind (ignoring age, keep-N, and in-use).
    public static func isEligibleKind(_ item: ScanItem) -> Bool {
        guard isAllowlistedRule(item.ruleID), !item.isVirtual else { return false }
        guard case .trash = item.cleanupMethod else { return false }
        var st = stat()
        guard lstat(item.path, &st) == 0 else { return true } // missing/symlink is caught by fastChecks
        switch st.st_mode & S_IFMT {
        case S_IFDIR:
            return true
        case S_IFREG:
            let ext = item.url.pathExtension.lowercased()
            return ext == "jsonl" || ext == "json"
        default:
            return false
        }
    }

    /// Project bucket for the "keep newest N sessions per project" rule.
    public static func projectBucketKey(for item: ScanItem) -> String? {
        guard isAllowlistedRule(item.ruleID) else { return nil }
        if item.ruleID == "codex.sessions" {
            let sessionsRoot = item.url
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            return "\(item.ruleID)|\(PathCanonicalizer.key(sessionsRoot.path).components.joined(separator: "/"))"
        }
        if item.ruleID == "claude-code.transcripts", let project = item.project {
            return "\(item.ruleID)|\(project.id)"
        }
        let parent = item.url.deletingLastPathComponent().path
        return "\(item.ruleID)|\(PathCanonicalizer.key(parent).components.joined(separator: "/"))"
    }

    /// Returns the canonical path keys of sessions that MUST be kept because they are among the newest `keepNewest`
    /// sessions in their project bucket. Reads metadata (`lstat` + `readdir`) on sibling sessions on disk so selecting
    /// only one session can still see the project's newer siblings.
    static func keptNewestPaths(for items: [ScanItem], keepNewest: Int,
                                includeDiskSiblings: Bool = true) -> Set<PathKey> {
        guard keepNewest > 0 else { return [] }
        struct Candidate {
            let key: PathKey
            let modified: Date
        }
        var buckets: [String: [PathKey: Date]] = [:]
        var diskScanRoots: [String: (ruleID: String, dir: URL)] = [:]

        for item in items where isAllowlistedRule(item.ruleID) {
            guard let bucket = projectBucketKey(for: item) else { continue }
            let key = PathCanonicalizer.key(item.path)
            let mtime = item.lastModified ?? .distantPast
            buckets[bucket, default: [:]][key] = max(buckets[bucket, default: [:]][key] ?? .distantPast, mtime)
            if includeDiskSiblings {
                let root: URL = item.ruleID == "codex.sessions"
                    ? item.url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    : item.url.deletingLastPathComponent()
                diskScanRoots[bucket] = (item.ruleID, root)
            }
        }

        for (bucket, info) in diskScanRoots {
            for sibling in enumerateBucketSiblings(ruleID: info.ruleID, root: info.dir) {
                if buckets[bucket]?[sibling.key] == nil {
                    buckets[bucket, default: [:]][sibling.key] = sibling.modified
                }
            }
        }

        var kept: Set<PathKey> = []
        for (_, map) in buckets {
            let sorted = map.map { Candidate(key: $0.key, modified: $0.value) }.sorted { a, b in
                if a.modified != b.modified { return a.modified > b.modified }
                return a.key.components.joined(separator: "/") > b.key.components.joined(separator: "/")
            }
            for c in sorted.prefix(keepNewest) {
                kept.insert(c.key)
            }
        }
        return kept
    }

    static func policyBlockers(for item: ScanItem, minAgeDays: Int, keepNewest: Int,
                               keptPaths: Set<PathKey>, now: Date) -> [CleanupBlocker] {
        guard isAllowlistedRule(item.ruleID), !item.isVirtual, case .trash = item.cleanupMethod else {
            return [.notCompressible]
        }
        guard isEligibleKind(item) else {
            return [.notCompressible]
        }
        var out: [CleanupBlocker] = []
        if let mtime = item.lastModified {
            let minAge = TimeInterval(max(0, minAgeDays)) * 86_400
            if now.timeIntervalSince(mtime) < minAge {
                out.append(.tooRecentToArchive(minAgeDays: minAgeDays))
            }
        } else {
            out.append(.tooRecentToArchive(minAgeDays: minAgeDays))
        }
        if keepNewest > 0, keptPaths.contains(PathCanonicalizer.key(item.path)) {
            out.append(.keptRecentSession(keepNewest: keepNewest))
        }
        return out
    }

    /// Maps an item path to `<tool>/<relative-path-to-tool-root>` under `$APP_SUPPORT/AIDiskKeeper/Archives/`.
    public static func archiveRelativePath(for originalPath: String, ruleID: String,
                                           environment: PathEnvironment) -> (tool: String, relativePath: String)? {
        guard isAllowlistedRule(ruleID) else { return nil }
        let cleanOriginal = PathNormalization.lexical(originalPath)
        let tool: String
        let roots: [String]
        switch ruleID {
        case "claude-code.transcripts", "claude-code.legacy-transcripts":
            tool = "claude-code"
            let claudeRoot = (try? PathTemplate("${CLAUDE_CONFIG_DIR:-~/.claude}").expand(in: environment))
                .flatMap { if case .path(let p) = $0 { return p } else { return nil } }
                ?? (environment.home + "/.claude")
            roots = [PathNormalization.lexical(claudeRoot), PathNormalization.lexical(environment.home)]
        case "codex.sessions", "codex.archived-sessions":
            tool = "codex"
            let codexRoot = (try? PathTemplate("${CODEX_HOME:-~/.codex}").expand(in: environment))
                .flatMap { if case .path(let p) = $0 { return p } else { return nil } }
                ?? (environment.home + "/.codex")
            roots = [PathNormalization.lexical(codexRoot), PathNormalization.lexical(environment.home)]
        case "continue.sessions":
            tool = "continue"
            roots = [PathNormalization.lexical(environment.home + "/.continue"), PathNormalization.lexical(environment.home)]
        default:
            return nil
        }

        for root in roots {
            let rootKey = PathCanonicalizer.key(root)
            let origKey = PathCanonicalizer.key(cleanOriginal)
            if origKey.components.count > rootKey.components.count,
               Array(origKey.components.prefix(rootKey.components.count)) == rootKey.components {
                let relComps = PathNormalization.components(cleanOriginal).dropFirst(PathNormalization.components(root).count)
                let joined = relComps.map(String.init).joined(separator: "/")
                if !joined.isEmpty, !relComps.contains("..") {
                    return (tool, joined)
                }
            }
        }

        let fallbackComps = PathNormalization.components(cleanOriginal).map(String.init)
        guard !fallbackComps.isEmpty, !fallbackComps.contains("..") else { return nil }
        return (tool, fallbackComps.joined(separator: "/"))
    }

    // MARK: Metadata-only sibling discovery

    private static func enumerateBucketSiblings(ruleID: String, root: URL) -> [(key: PathKey, modified: Date)] {
        let fm = FileManager.default
        if ruleID == "codex.sessions" {
            return enumerateDepth3Directories(root: root, fm: fm)
        }
        guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: []) else {
            return []
        }
        var out: [(PathKey, Date)] = []
        for child in children {
            let name = child.lastPathComponent
            if ruleID == "claude-code.transcripts" && !name.lowercased().hasSuffix(".jsonl") { continue }
            if ruleID == "continue.sessions" && (!name.lowercased().hasSuffix(".json") || name == "sessions.json") { continue }
            var st = stat()
            guard lstat(child.path, &st) == 0, (st.st_mode & S_IFMT) != S_IFLNK else { continue }
            let d = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
            out.append((PathCanonicalizer.key(child.path), d))
        }
        return out
    }

    private static func enumerateDepth3Directories(root: URL, fm: FileManager) -> [(key: PathKey, modified: Date)] {
        var out: [(PathKey, Date)] = []
        guard let years = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        for y in years where isPlainDirectory(y.path) {
            guard let months = try? fm.contentsOfDirectory(at: y, includingPropertiesForKeys: nil) else { continue }
            for m in months where isPlainDirectory(m.path) {
                guard let days = try? fm.contentsOfDirectory(at: m, includingPropertiesForKeys: nil) else { continue }
                for d in days {
                    var st = stat()
                    guard lstat(d.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
                    let mod = newestMtimeMetadataOnly(dir: d.path, fallback: st.st_mtimespec)
                    out.append((PathCanonicalizer.key(d.path), mod))
                }
            }
        }
        return out
    }

    private static func isPlainDirectory(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    private static func newestMtimeMetadataOnly(dir: String, fallback: timespec) -> Date {
        var newest = Double(fallback.tv_sec) + Double(fallback.tv_nsec) / 1e9
        if let kids = try? FileManager.default.contentsOfDirectory(atPath: dir) {
            for k in kids {
                var st = stat()
                let p = dir + "/" + k
                if lstat(p, &st) == 0 {
                    let t = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
                    if t > newest { newest = t }
                }
            }
        }
        return Date(timeIntervalSince1970: newest)
    }
}
