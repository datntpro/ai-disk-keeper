import Darwin
import Foundation
import XCTest
@testable import DiskKeeperCore

final class LogArchiveManifestTests: XCTestCase {
    private var dir: URL!
    private var manifestURL: URL { dir.appendingPathComponent("Archives/manifest.jsonl") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ManifestTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeEntry(_ i: Int) -> LogArchiveManifestEntry {
        LogArchiveManifestEntry(
            originalPath: "/tmp/orig/\(i).jsonl",
            archivePath: "/tmp/arch/\(i).jsonl.gz",
            size: Int64(100 + i),
            mtime: Date(timeIntervalSince1970: 1_700_000_000 + Double(i)),
            sha256Original: String(repeating: "a", count: 64),
            sha256Archive: String(repeating: "b", count: 64),
            archivedAt: Date(timeIntervalSince1970: 1_700_000_500 + Double(i)),
            runID: UUID()
        )
    }

    func testConcurrentAppendsAndPermissionsAndCorruptLineTolerated() async throws {
        let manifest = LogArchiveManifest(fileURL: manifestURL)
        await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<25 {
                let e = makeEntry(i)
                group.addTask { try await manifest.append(e) }
            }
        }

        // Verify directory 0700 and file 0600.
        var dirSt = stat()
        XCTAssertEqual(lstat(manifestURL.deletingLastPathComponent().path, &dirSt), 0)
        XCTAssertEqual(dirSt.st_mode & 0o777, 0o700)
        var fileSt = stat()
        XCTAssertEqual(lstat(manifestURL.path, &fileSt), 0)
        XCTAssertEqual(fileSt.st_mode & 0o777, 0o600)

        let entries = try await manifest.entries()
        XCTAssertEqual(entries.count, 25)

        // Inject a corrupt line and mark one restored.
        let fh = try FileHandle(forWritingTo: manifestURL)
        try fh.seekToEnd()
        try fh.write(contentsOf: Data("{not valid json\n".utf8))
        try fh.close()

        try await manifest.markRestored(archivePath: "/tmp/arch/3.jsonl.gz", restoredPath: "/tmp/orig/3.jsonl")
        let after = try await manifest.entries()
        XCTAssertEqual(after.count, 25)
        let restored = after.first { $0.archivePath == "/tmp/arch/3.jsonl.gz" }
        XCTAssertNotNil(restored?.restoredAt)
        XCTAssertEqual(restored?.restoredPath, "/tmp/orig/3.jsonl")
    }
}
