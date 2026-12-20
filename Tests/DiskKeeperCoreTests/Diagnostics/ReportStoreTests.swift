import XCTest
@testable import DiskKeeperCore

final class ReportStoreTests: XCTestCase {
    private var root: URL!
    private var dir: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        (root, dir) = Diag.tempDirectory()
    }

    override func tearDown() {
        // Restore permissions a test may have removed, then delete.
        chmod(dir.path, 0o700)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeStore() -> ReportStore { ReportStore(directory: dir, clock: { [now] in now }) }

    // MARK: A7 / B5 / B6 caps

    func test_A7_21st_report_evicts_the_oldest() throws {
        let store = makeStore()
        for i in 0..<21 { try store.save(Diag.report(date: now.addingTimeInterval(Double(i - 100)))) }
        let list = store.list()
        XCTAssertEqual(list.count, 20)
        XCTAssertEqual(list.map(\.report.date).min(), now.addingTimeInterval(-99))   // the i == 0 report is gone
    }

    func test_B5_20_reports_do_not_evict_and_21_does() throws {
        let store = makeStore()
        for i in 0..<20 { try store.save(Diag.report(date: now.addingTimeInterval(Double(-i)))) }
        XCTAssertEqual(store.count(), 20)
        try store.save(Diag.report(date: now.addingTimeInterval(1)))
        XCTAssertEqual(store.count(), 20)
    }

    func test_A7_total_folder_size_stays_within_2MB() throws {
        let store = makeStore()
        for i in 0..<14 { try store.save(Diag.bulkyReport(date: now.addingTimeInterval(Double(i)), bytes: 240_000)) }
        XCTAssertLessThanOrEqual(Diag.totalBytes(in: dir), ReportStore.maxTotalBytes)
    }

    func test_B6_big_new_report_evicts_oldest_first_and_never_itself() throws {
        let store = makeStore()
        var names: [String] = []
        for i in 0..<8 { names.append(try store.save(Diag.bulkyReport(date: now.addingTimeInterval(Double(i)), bytes: 240_000))) }
        XCTAssertEqual(store.count(), 8)                       // about 1.9 MB: nothing evicted yet
        let newest = try store.save(Diag.bulkyReport(date: now.addingTimeInterval(100), bytes: 250_000))
        let kept = Set(store.list().map(\.fileName))
        XCTAssertTrue(kept.contains(newest), "the new report must never be evicted")
        XCTAssertFalse(kept.contains(names[0]), "the oldest goes first")
        XCTAssertTrue(kept.contains(names[7]))
        XCTAssertLessThanOrEqual(Diag.totalBytes(in: dir), ReportStore.maxTotalBytes)
    }

    func test_B6_a_single_report_over_2MB_is_truncated_before_it_is_written() throws {
        let store = makeStore()
        let name = try store.save(Diag.report(date: now, pad: 3_000_000))
        let stored = try XCTUnwrap(store.list().first { $0.fileName == name })
        XCTAssertEqual(stored.report.truncated, true)
        XCTAssertLessThanOrEqual(Diag.totalBytes(in: dir), ReportStore.maxReportBytes)
    }

    func test_B5_exactly_256KB_is_kept_whole_and_one_byte_more_is_truncated() throws {
        let base = ReportStore.fit(Diag.report(date: now, pad: 0)).1.count
        let exact = ReportStore.maxReportBytes - base
        let (r1, d1) = ReportStore.fit(Diag.report(date: now, pad: exact))
        XCTAssertEqual(d1.count, ReportStore.maxReportBytes)
        XCTAssertNil(r1.truncated)
        let (r2, d2) = ReportStore.fit(Diag.report(date: now, pad: exact + 1))
        XCTAssertEqual(r2.truncated, true)
        XCTAssertLessThanOrEqual(d2.count, ReportStore.maxReportBytes)
    }

    func test_A7_report_over_256KB_is_cut_and_marked_truncated_on_disk() throws {
        let store = makeStore()
        try store.save(Diag.report(date: now, pad: 300_000))
        let stored = try XCTUnwrap(store.list().first)
        XCTAssertEqual(stored.report.truncated, true)
        XCTAssertTrue(stored.rawJSON.contains("\"truncated\" : true"))
    }

    func test_B5_exactly_90_days_is_kept_and_90_days_plus_one_second_is_removed() throws {
        let store = makeStore()
        let keep = Diag.report(date: now.addingTimeInterval(-ReportStore.maxAge))
        let drop = Diag.report(date: now.addingTimeInterval(-ReportStore.maxAge - 1))
        try store.save(keep)
        try store.save(drop)           // the new report is exempt from its own save ...
        XCTAssertEqual(store.count(), 2)
        try store.save(Diag.report(date: now))   // ... and goes at the next prune
        let dates = Set(store.list().map(\.report.date))
        XCTAssertTrue(dates.contains(keep.date))
        XCTAssertFalse(dates.contains(drop.date))
    }

    // MARK: B8

    func test_B8_empty_store_lists_nothing_and_deleteAll_is_harmless_and_creates_nothing() {
        let store = makeStore()
        XCTAssertEqual(store.list(), [])
        XCTAssertEqual(store.count(), 0)
        store.deleteAll()
        store.delete("20261218T070211Z-crash-aaaaaaaa.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    // MARK: C1 / C2 / C5

    func test_C1_corrupt_and_empty_files_are_skipped_in_the_list_and_removed_by_deleteAll() throws {
        let store = makeStore()
        try store.save(Diag.report(date: now))
        FileManager.default.createFile(atPath: dir.appendingPathComponent("20261218T070211Z-crash-aaaaaaaa.json").path, contents: Data("{not json".utf8))
        FileManager.default.createFile(atPath: dir.appendingPathComponent("20261218T070212Z-hang-bbbbbbbb.json").path, contents: Data())
        XCTAssertEqual(store.list().count, 1)
        store.deleteAll()
        XCTAssertEqual(store.list().count, 0)
        XCTAssertFalse(Diag.names(in: dir).contains { $0.hasSuffix(".json") })
    }

    func test_C2_a_failed_write_leaves_no_file_and_does_not_crash() throws {
        let store = makeStore()
        try store.save(Diag.report(date: now))     // creates the folder
        XCTAssertEqual(chmod(dir.path, 0o500), 0)   // read-only for the owner: the write must fail
        XCTAssertThrowsError(try store.save(Diag.report(date: now.addingTimeInterval(1))))
        XCTAssertEqual(Diag.names(in: dir).count, 1)   // only the first report, no temporary leftovers
    }

    func test_C5_folder_is_0700_and_files_are_0600() throws {
        let store = makeStore()
        let name = try store.save(Diag.report(date: now))
        XCTAssertEqual(Diag.mode(dir), 0o700)
        XCTAssertEqual(Diag.mode(dir.appendingPathComponent(name)), 0o600)
    }

    func test_C5_an_existing_wider_folder_is_tightened_before_writing() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        chmod(dir.path, 0o755)
        let store = makeStore()
        let name = try store.save(Diag.report(date: now))
        XCTAssertEqual(Diag.mode(dir), 0o700)
        XCTAssertEqual(Diag.mode(dir.appendingPathComponent(name)), 0o600)
    }

    // MARK: D1 / D2 / D3

    func test_D1_a_symlinked_Diagnostics_folder_is_never_written_or_deleted_through() throws {
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let victim = outside.appendingPathComponent("20261218T070211Z-crash-aaaaaaaa.json")
        FileManager.default.createFile(atPath: victim.path, contents: Data("{}".utf8))
        try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: outside)
        let store = makeStore()
        XCTAssertThrowsError(try store.save(Diag.report(date: now)))
        XCTAssertEqual(store.list(), [])
        store.delete(victim.lastPathComponent)
        store.deleteAll()
        store.prune()
        XCTAssertEqual(Diag.names(in: outside), [victim.lastPathComponent])   // untouched, nothing new
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.path))
    }

    func test_D1_a_symlinked_report_file_is_not_read_and_its_target_is_not_deleted() throws {
        let store = makeStore()
        try store.save(Diag.report(date: now))
        let target = root.appendingPathComponent("precious.json")
        FileManager.default.createFile(atPath: target.path, contents: Data("precious".utf8))
        let link = dir.appendingPathComponent("20261218T070211Z-crash-cccccccc.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(store.count(), 1)
        store.delete(link.lastPathComponent)
        store.deleteAll()
        store.prune()
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "precious")
    }

    func test_D2_unknown_files_are_not_listed_and_never_deleted() throws {
        let store = makeStore()
        try store.save(Diag.report(date: now))
        let strangers = ["notes.txt", "20261218T070211Z-crash-ZZZZZZZZ.json", "20261218T070211Z-cpu-aaaaaaaa.json", "x.json",
                         "../escape.json", ".DS_Store"]
        for s in strangers where !s.contains("/") {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(s).path, contents: Data("{}".utf8))
        }
        for i in 0..<25 { try store.save(Diag.report(date: now.addingTimeInterval(Double(i)))) }   // pruning runs
        XCTAssertEqual(store.count(), 20)
        store.delete("notes.txt")
        store.deleteAll()
        for s in strangers where !s.contains("/") { XCTAssertTrue(Diag.names(in: dir).contains(s), "\(s) was deleted") }
    }

    func test_D3_file_names_are_made_by_the_app_and_never_from_payload_data() throws {
        let store = makeStore()
        var r = Diag.report(date: now)
        r.appVersion = "../../evil"
        r.osVersion = "/etc/passwd"
        r.summary.reason = "../../../x"
        r.payload = .object(["name": .string("../../outside.json"), "kind": .string("/tmp/x")])
        let name = try store.save(r)
        XCTAssertTrue(ReportStore.isReportName(name))
        XCTAssertFalse(name.contains("/") || name.contains(".."))
        XCTAssertEqual(Diag.names(in: dir), [name])
        XCTAssertEqual(Diag.names(in: root).sorted(), ["AIDiskKeeper"])
    }

    func test_D3_report_names_follow_the_pattern() {
        XCTAssertTrue(ReportStore.isReportName("20261218T070211Z-crash-0a1b2c3d.json"))
        XCTAssertTrue(ReportStore.isReportName("20261218T070211Z-hang-0a1b2c3d.json"))
        for bad in ["a/20261218T070211Z-crash-0a1b2c3d.json", "20261218T070211Z-crash-0a1b2c3d.json.bak", "20261218T070211Z-crash-0A1B2C3D.json",
                    "../20261218T070211Z-crash-0a1b2c3d.json", "20261218T070211Z-cpu-0a1b2c3d.json", ""] {
            XCTAssertFalse(ReportStore.isReportName(bad), bad)
        }
    }

    func test_B3_an_interrupted_write_leftover_does_not_stop_deleteAll_from_removing_the_folder() throws {
        let store = makeStore()
        try store.save(Diag.report(date: now))
        FileManager.default.createFile(atPath: dir.appendingPathComponent(".tmp-0a1b2c3d").path, contents: Data("half".utf8))
        FileManager.default.createFile(atPath: dir.appendingPathComponent(".tmp-notours").path, contents: Data("keep".utf8))
        store.deleteAll()
        XCTAssertEqual(Diag.names(in: dir), [".tmp-notours"])   // only our own temp pattern goes; unknown files stay
        try FileManager.default.removeItem(at: dir.appendingPathComponent(".tmp-notours"))
        FileManager.default.createFile(atPath: dir.appendingPathComponent(".tmp-0a1b2c3d").path, contents: Data("half".utf8))
        store.deleteAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func test_B3_old_temp_leftovers_are_pruned_but_a_fresh_one_is_left_alone() throws {
        let store = makeStore()
        try store.save(Diag.report(date: now))
        let old = dir.appendingPathComponent(".tmp-aaaaaaaa"), fresh = dir.appendingPathComponent(".tmp-bbbbbbbb")
        for f in [old, fresh] { FileManager.default.createFile(atPath: f.path, contents: Data("x".utf8)) }
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-7200)], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-10)], ofItemAtPath: fresh.path)
        store.prune()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
    }

    func test_deleteAll_removes_the_folder_when_it_holds_only_reports() throws {
        let store = makeStore()
        try store.save(Diag.report(date: now))
        store.deleteAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func test_delete_removes_exactly_one() throws {
        let store = makeStore()
        let a = try store.save(Diag.report(date: now))
        try store.save(Diag.report(date: now.addingTimeInterval(1)))
        store.delete(a)
        XCTAssertEqual(store.count(), 1)
        XCTAssertFalse(store.list().contains { $0.fileName == a })
    }
}
