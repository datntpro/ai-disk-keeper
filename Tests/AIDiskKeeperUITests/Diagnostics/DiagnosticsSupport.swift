import Foundation

/// Repo-root helpers for the source and document scans (the UI test target cannot see the Core test helpers).
enum Diag {
    static var repoRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) { return url }
        }
        fatalError("repository root not found")
    }

    static func swiftFiles(under relative: String) -> [URL] {
        let base = repoRoot.appendingPathComponent(relative)
        let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
        return (e?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "swift" }
    }

    static func names(in dir: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }

    static func text(_ relative: String) throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent(relative), encoding: .utf8)
    }
}
