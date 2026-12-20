import Foundation
@testable import DiskKeeperCore

/// Builders for MetricKit-shaped diagnostics and a temp folder, shared by the M2 tests.
enum Diag {
    static let identity = Redactor.Identity(
        userName: "alice", fullName: "Alice Nguyễn",
        hostNames: ["Alices-MacBook-Pro.local", "Alice's MacBook Pro"], home: "/Users/alice")

    static var redactor: Redactor { Redactor(identity) }

    static func crashJSON(message: String? = "open failed: ~/Projects/client-x/node_modules", frames: Bool = true) -> Data {
        var meta: [String: Any] = [
            "appVersion": "1.1.0", "appBuildVersion": "42", "osVersion": "macOS 15.2 (24C101)", "deviceType": "Mac15,3",
            "exceptionType": 1, "signal": 11,
        ]
        if let message { meta["exceptionReason"] = ["composedMessage": message, "className": "NSException"] }
        var d: [String: Any] = ["diagnosticMetaData": meta, "version": "1.0.0"]
        if frames {
            d["callStackTree"] = ["callStacks": [["threadAttributed": true, "callStackRootFrames": [[
                "binaryName": "AIDiskKeeper", "symbolName": "main", "offsetIntoSymbol": 4, "sampleCount": 1,
                "subFrames": [["binaryName": "AIDiskKeeperUI", "symbolName": "ScanModel.run()", "offsetIntoSymbol": 1040, "sampleCount": 1,
                               "subFrames": [["binaryName": "DiskKeeperCore", "symbolName": "SizeCache.lookup(_:)", "offsetIntoSymbol": 88,
                                              "sampleCount": 1,
                                              "subFrames": [["binaryName": "DiskKeeperCore", "symbolName": "ScanEngine.measure(_:)",
                                                             "offsetIntoSymbol": 212, "sampleCount": 1]]]]]]]]]]]
        }
        return try! JSONSerialization.data(withJSONObject: d)
    }

    static func hangJSON(seconds: String = "2.4 sec") -> Data {
        let d: [String: Any] = ["diagnosticMetaData": ["appVersion": "1.1.0", "appBuildVersion": "42", "osVersion": "macOS 15.2 (24C101)",
                                                       "deviceType": "Mac15,3", "hangDuration": seconds]]
        return try! JSONSerialization.data(withJSONObject: d)
    }

    static func cpuJSON() -> Data { try! JSONSerialization.data(withJSONObject: ["diagnosticMetaData": ["totalCPUTime": "10 sec"]]) }

    static func payload(begin: Date, _ items: [(RawDiagnosticCategory, Data)]) -> RawDiagnosticPayload {
        RawDiagnosticPayload(begin: begin, diagnostics: items.map { RawDiagnostic(category: $0.0, json: $0.1) })
    }

    static func report(_ kind: DiagnosticKind = .crash, date: Date, pad: Int = 0) -> DiagnosticReport {
        DiagnosticReport(kind: kind, date: date, appVersion: "1.1.0 (42)", osVersion: "macOS 15.2 (24C101)",
                         summary: DiagnosticSummary(reason: "EXC_BAD_ACCESS (SIGSEGV)", topFrames: ["DiskKeeperCore  ScanEngine.measure(_:) + 212"]),
                         payload: .object(["pad": .string(String(repeating: "a", count: pad))]))
    }

    /// A report whose payload is many 1 KB strings: about `bytes` long and below the 256 KB cut when `bytes` is.
    static func bulkyReport(date: Date, bytes: Int) -> DiagnosticReport {
        var r = report(date: date)
        r.payload = .object(["chunks": .array((0..<(bytes / 1000)).map { .string(String(repeating: String($0 % 10), count: 1000)) })])
        return r
    }

    /// A fresh `<tmp>/Application Support/AIDiskKeeper/Diagnostics` (not created) and its cleanup.
    static func tempDirectory() -> (root: URL, diagnostics: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("adk-diag-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (root, root.appendingPathComponent("AIDiskKeeper/Diagnostics"))
    }

    static func mode(_ url: URL) -> mode_t {
        var st = stat()
        lstat(url.path, &st)
        return st.st_mode & 0o7777
    }

    static func names(in dir: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }

    static func totalBytes(in dir: URL) -> Int {
        names(in: dir).reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent($1).path)[.size] as? Int) ?? 0) }
    }

    /// The repository root (from this file), for the source and document scans.
    static var repoRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) { return url }
        }
        fatalError("repository root not found")
    }

    /// Swift files under `relative` (a folder under the repo root).
    static func swiftFiles(under relative: String) -> [URL] {
        let base = repoRoot.appendingPathComponent(relative)
        let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
        return (e?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "swift" }
    }
}
