import XCTest
@testable import DiskKeeperCore

final class DiagnosticIngestTests: XCTestCase {
    private var root: URL!
    private var dir: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() { (root, dir) = Diag.tempDirectory() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func ingest(_ payloads: [RawDiagnosticPayload], enabledAt: Date? = nil) -> (names: [String], store: ReportStore) {
        let store = ReportStore(directory: dir)
        return (DiagnosticIngest.ingest(payloads, enabledAt: enabledAt ?? t0.addingTimeInterval(-3600), redactor: Diag.redactor, store: store), store)
    }

    func test_A4_one_crash_is_one_report_with_date_kind_versions_and_a_readable_reason() throws {
        let (names, store) = ingest([Diag.payload(begin: t0, [(.crash, Diag.crashJSON())])])
        XCTAssertEqual(names.count, 1)
        let r = try XCTUnwrap(store.list().first).report
        XCTAssertEqual(r.kind, .crash)
        XCTAssertEqual(r.date, t0)
        XCTAssertEqual(r.appVersion, "1.1.0 (42)")
        XCTAssertEqual(r.osVersion, "macOS 15.2 (24C101)")
        XCTAssertEqual(r.summary.reason, "EXC_BAD_ACCESS (SIGSEGV)")
        XCTAssertEqual(r.summary.deviceType, "Mac15,3")
        XCTAssertEqual(r.summary.topFrames.first, "DiskKeeperCore  ScanEngine.measure(_:) + 212")
        XCTAssertEqual(r.summary.topFrames.count, 3)
    }

    func test_A4_a_hang_is_one_report_with_its_duration() throws {
        let (names, store) = ingest([Diag.payload(begin: t0, [(.hang, Diag.hangJSON(seconds: "2.4 sec"))])])
        XCTAssertEqual(names.count, 1)
        let r = try XCTUnwrap(store.list().first).report
        XCTAssertEqual(r.kind, .hang)
        XCTAssertEqual(try XCTUnwrap(r.summary.hangSeconds), 2.4, accuracy: 0.001)
        XCTAssertNil(r.summary.reason)
    }

    func test_A5_cpu_and_disk_write_exceptions_are_dropped_and_nothing_is_written() {
        let (names, store) = ingest([Diag.payload(begin: t0, [(.cpuException, Diag.cpuJSON()), (.diskWriteException, Diag.cpuJSON())])])
        XCTAssertEqual(names, [])
        XCTAssertEqual(store.list(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func test_B4_a_payload_with_two_crashes_a_hang_and_a_cpu_exception_gives_three_files() {
        let p = Diag.payload(begin: t0, [(.crash, Diag.crashJSON()), (.cpuException, Diag.cpuJSON()), (.hang, Diag.hangJSON()), (.crash, Diag.crashJSON())])
        let (names, _) = ingest([p])
        XCTAssertEqual(names.count, 3)
        XCTAssertEqual(Diag.names(in: dir).count, 3)
    }

    func test_A8_a_payload_that_began_before_enabling_is_never_stored() {
        let (names, store) = ingest([Diag.payload(begin: t0.addingTimeInterval(-1), [(.crash, Diag.crashJSON())])], enabledAt: t0)
        XCTAssertEqual(names, [])
        XCTAssertEqual(store.count(), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func test_A8_a_payload_that_began_exactly_at_the_enable_time_is_kept() {
        let (names, _) = ingest([Diag.payload(begin: t0, [(.crash, Diag.crashJSON())])], enabledAt: t0)
        XCTAssertEqual(names.count, 1)
    }

    func test_B13_a_payload_dated_in_the_future_is_kept_without_a_crash() {
        let future = Date(timeIntervalSince1970: 4_000_000_000)   // 2096
        let (names, store) = ingest([Diag.payload(begin: future, [(.crash, Diag.crashJSON())])])
        XCTAssertEqual(names.count, 1)
        XCTAssertEqual(store.list().first?.report.date, future)
        XCTAssertTrue(names[0].hasPrefix("2096"))
    }

    func test_B13_extreme_dates_do_not_crash() {
        for d in [Date.distantFuture, Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: -1)] {
            _ = ingest([Diag.payload(begin: d, [(.hang, Diag.hangJSON())])], enabledAt: .distantPast)
        }
    }

    func test_B13_a_clock_skewed_payload_before_the_enable_time_is_dropped() {
        // The user's clock jumped back after enabling: the payload looks older than the enable time and is dropped.
        let (names, _) = ingest([Diag.payload(begin: t0.addingTimeInterval(-86_400), [(.crash, Diag.crashJSON())])], enabledAt: t0)
        XCTAssertEqual(names, [])
    }

    func test_C4_a_payload_with_no_exception_and_no_call_stack_still_gives_a_valid_report() throws {
        let (names, store) = ingest([Diag.payload(begin: t0, [(.crash, Diag.crashJSON(message: nil, frames: false)),
                                                              (.crash, Data("{}".utf8)), (.hang, Data("{\"diagnosticMetaData\":{}}".utf8))])])
        XCTAssertEqual(names.count, 3)
        for s in store.list() {
            XCTAssertTrue(s.report.summary.topFrames.isEmpty)
            XCTAssertNil(s.report.summary.message)
        }
    }

    func test_C4_unparseable_diagnostic_data_is_skipped_without_a_crash() {
        let (names, _) = ingest([Diag.payload(begin: t0, [(.crash, Data("not json".utf8)), (.crash, Data())])])
        XCTAssertEqual(names, [])
    }

    func test_A2_old_settings_json_decodes_with_reports_off_and_keeps_other_settings() throws {
        let old = Data(#"{"schemaVersion":1,"language":"vi","hasCompletedOnboarding":true,"useScanCache":false}"#.utf8)
        let s = try DiskKeeperJSON.makeDecoder().decode(AppSettings.self, from: old)
        XCTAssertFalse(s.crashReportsEnabled)
        XCTAssertNil(s.crashReportsEnabledAt)
        XCTAssertEqual(s.language, "vi")
        XCTAssertTrue(s.hasCompletedOnboarding)
        XCTAssertFalse(s.useScanCache)
    }

    func test_A2_new_keys_round_trip() throws {
        var s = AppSettings()
        s.crashReportsEnabled = true
        s.crashReportsEnabledAt = t0
        let data = try DiskKeeperJSON.makeEncoder().encode(s)
        let back = try DiskKeeperJSON.makeDecoder().decode(AppSettings.self, from: data)
        XCTAssertTrue(back.crashReportsEnabled)
        XCTAssertEqual(back.crashReportsEnabledAt, t0)
    }

    /// The real store reads settings.json with a plain JSONDecoder: the enable time must survive a save and a load,
    /// or every launch after turning reports on would discard all the user's settings.
    func test_A2_the_enable_time_survives_a_real_save_and_load_through_SettingsStore() throws {
        let url = root.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: url)
        var s = AppSettings()
        s.language = "vi"
        s.crashReportsEnabled = true
        s.crashReportsEnabledAt = t0
        try store.save(s)
        let (loaded, warning) = store.load()
        XCTAssertNil(warning)
        XCTAssertTrue(loaded.crashReportsEnabled)
        XCTAssertEqual(loaded.crashReportsEnabledAt, t0)
        XCTAssertEqual(loaded.language, "vi")
        XCTAssertNotNil(store.readIfRecovered())
        XCTAssertNoThrow(try store.save(loaded))   // guardExistingFile reads it back too
    }

    func test_A2_the_default_is_off() {
        XCTAssertFalse(AppSettings().crashReportsEnabled)
        XCTAssertFalse(AppSettings.defaults.crashReportsEnabled)
    }
}
