import XCTest
@testable import DiskKeeperCore

/// Real FSEvents history on a temp tree (never the user's files).
final class FSEventsJournalTests: XCTestCase {
    func testInPlaceAppendInNestedFileIsReported() async throws {
        let tmp = try TemporaryDirectory()
        defer { tmp.cleanup() }
        let f = try tmp.file("a/b/c/data.log", bytes: 100)
        guard let device = SizeCache.dataVolumeDevice() else { throw XCTSkip("no Data volume") }
        let journal = LiveFSEventsJournal()
        let since = journal.currentEventID()
        let h = try FileHandle(forWritingTo: f)
        try h.seekToEnd()
        try h.write(contentsOf: Data(repeating: 0x42, count: 100))
        try h.close()

        // The file itself, or the directory holding it, must be reported (so the item containing it is invalidated).
        let want = PathCanonicalizer.key(f.path).components
        let parent = Array(want.dropLast())
        func reports(_ paths: [String]) -> Bool {
            Set(paths.map { PathCanonicalizer.key($0).components }).contains { $0 == want || $0 == parent }
        }

        // FSEvents delivers an append to the persistent history with latency (and the busy CI volume can report a
        // transient `.invalidateAll`). A single query races that latency, which is the flake in #169. Re-query the
        // same `since` until the append shows up, bounded by a deadline — this waits for the event instead of
        // assuming it is already there, without weakening what the test checks: it still fails if the append is
        // never reported.
        let deadline = Date().addingTimeInterval(10)
        var last: JournalResult = .changed([])
        repeat {
            last = await journal.changedPaths(since: since, device: device)
            if case .changed(let paths) = last, reports(paths) { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        } while Date() < deadline

        if case .changed(let paths) = last {
            XCTFail("no event for \(f.path) within timeout; last got \(paths.prefix(5))")
        } else {
            XCTFail("journal gave up: \(last)")
        }
    }

    func testUUIDIsStablePerDevice() throws {
        guard let device = SizeCache.dataVolumeDevice() else { throw XCTSkip("no Data volume") }
        let j = LiveFSEventsJournal()
        XCTAssertNotNil(j.volumeUUID(device: device))
        XCTAssertEqual(j.volumeUUID(device: device), j.volumeUUID(device: device))
    }
}
