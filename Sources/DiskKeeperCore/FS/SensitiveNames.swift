import Darwin
import Foundation

/// Matches an entry name against `ProtectedPaths.builtInBasenames` without allocating per entry: the walker calls it
/// for every file of every sized folder. ASCII names (all but exotic ones) are compared as lowercased bytes against each
/// pattern split at its single `*`; anything else falls back to the full glob matcher, which folds case and Unicode.
enum SensitiveNames {
    private struct Shape {
        let prefix: [UInt8]
        let suffix: [UInt8]
        /// No `*` in the template: the whole name must equal `prefix`.
        let exact: Bool
    }

    /// Built-in templates have at most one `*` and no `?` or `[`; `SensitiveNamesTests` pins that.
    private static let shapes: [Shape] = ProtectedPaths.builtInBasenames.map { p in
        let t = Array(p.template.lowercased().utf8)
        guard let star = t.firstIndex(of: UInt8(ascii: "*")) else { return Shape(prefix: t, suffix: [], exact: true) }
        return Shape(prefix: Array(t[..<star]), suffix: Array(t[(star + 1)...]), exact: false)
    }

    private static let foldedGlobs = ProtectedPaths.builtInBasenames.map { PathCanonicalizer.fold($0.template) }

    /// True when `name` matches a protected basename pattern, exactly as `ProtectedPaths` would.
    static func matches(_ name: UnsafeBufferPointer<UInt8>) -> Bool {
        if name.contains(where: { $0 >= 0x80 }) {
            let folded = PathCanonicalizer.fold(String(decoding: name, as: UTF8.self))
            return foldedGlobs.contains { GlobMatcher.matches(pattern: $0, component: folded) }
        }
        @inline(__always) func lower(_ b: UInt8) -> UInt8 { b >= 0x41 && b <= 0x5A ? b | 0x20 : b }
        for s in shapes {
            if s.exact {
                if name.count == s.prefix.count, zip(name, s.prefix).allSatisfy({ lower($0) == $1 }) { return true }
            } else if name.count >= s.prefix.count + s.suffix.count,
                      zip(name, s.prefix).allSatisfy({ lower($0) == $1 }),
                      zip(name.suffix(s.suffix.count), s.suffix).allSatisfy({ lower($0) == $1 }) {
                return true
            }
        }
        return false
    }

    /// The entry's own name when it matches, else nil.
    static func protectedName(of ent: UnsafeMutablePointer<FTSENT>) -> String? {
        let nameLength = Int(ent.pointee.fts_namelen), pathLength = Int(ent.pointee.fts_pathlen)
        guard nameLength > 0, pathLength >= nameLength, let path = ent.pointee.fts_path else { return nil }
        let name = UnsafeBufferPointer(start: UnsafeRawPointer(path).assumingMemoryBound(to: UInt8.self) + (pathLength - nameLength),
                                       count: nameLength)
        return matches(name) ? String(decoding: name, as: UTF8.self) : nil
    }
}
