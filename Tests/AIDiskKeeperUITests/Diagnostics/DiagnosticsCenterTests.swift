import AppKit
import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class FakeDiagnosticSource: DiagnosticSource {
    var startCount = 0
    var stopCount = 0
    var handler: (@MainActor ([RawDiagnosticPayload]) -> Void)?
    func start(handler: @escaping @MainActor ([RawDiagnosticPayload]) -> Void) { startCount += 1; self.handler = handler }
    func stop() { stopCount += 1; handler = nil }
}

final class DiagBox<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

/// One center wired to temp folders, a fake MetricKit source, a controllable clock, a fake browser and clipboard.
@MainActor
struct DiagRig {
    let root: URL
    let env: PathEnvironment
    let model: SettingsModel
    let center: DiagnosticsCenter
    let source = FakeDiagnosticSource()
    let clock = DiagBox(Date(timeIntervalSince1970: 1_800_000_000))
    let opened = DiagBox<[URL]>([])
    let pasted = DiagBox<[String]>([])
    var store: ReportStore { ReportStore(directory: ReportStore.defaultDirectory(environment: env)) }
    var diagnosticsDir: URL { ReportStore.defaultDirectory(environment: env) }

    init() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("adk-m2-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let home = root.path
        env = PathEnvironment(home: home, temporaryDirectory: home + "/tmp")
        let settingsURL = root.appendingPathComponent("settings.json")
        model = SettingsModel(store: SettingsStore(fileURL: settingsURL), environment: env, probe: { .unknown }, diagnosticSource: source)
        let opened = opened, pasted = pasted, clock = clock
        center = DiagnosticsCenter(
            settings: model, store: ReportStore(directory: ReportStore.defaultDirectory(environment: env), clock: { clock.value }),
            source: source, redactor: { Redactor(Redactor.Identity(userName: "alice", fullName: "Alice", hostNames: ["Alices-Mac.local"], home: home)) },
            clock: { clock.value }, opener: { opened.value.append($0) }, pasteboard: { pasted.value.append($0) })
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    func crash(at offset: TimeInterval, message: String = "open failed: ~/Projects/client-x/node_modules") -> RawDiagnosticPayload {
        RawDiagnosticPayload(begin: clock.value.addingTimeInterval(offset), diagnostics: [
            RawDiagnostic(category: .crash, json: Self.crashJSON(message: message))])
    }

    func hang(at offset: TimeInterval) -> RawDiagnosticPayload {
        let d: [String: Any] = ["diagnosticMetaData": ["appVersion": "1.1.0", "appBuildVersion": "42", "osVersion": "macOS 15.2 (24C101)",
                                                       "deviceType": "Mac15,3", "hangDuration": "2.4 sec"]]
        return RawDiagnosticPayload(begin: clock.value.addingTimeInterval(offset), diagnostics: [
            RawDiagnostic(category: .hang, json: try! JSONSerialization.data(withJSONObject: d))])
    }

    static func crashJSON(message: String) -> Data {
        let frame: [String: Any] = ["binaryName": "DiskKeeperCore", "symbolName": "ScanEngine.measure(_:)", "offsetIntoSymbol": 212]
        let d: [String: Any] = [
            "diagnosticMetaData": ["appVersion": "1.1.0", "appBuildVersion": "42", "osVersion": "macOS 15.2 (24C101)", "deviceType": "Mac15,3",
                                   "exceptionType": 1, "signal": 11, "exceptionReason": ["composedMessage": message]],
            "callStackTree": ["callStacks": [["threadAttributed": true, "callStackRootFrames": [frame]]]],
        ]
        return try! JSONSerialization.data(withJSONObject: d)
    }

    func enable() { center.setEnabled(true) }
}

@MainActor
final class DiagnosticsCenterTests: XCTestCase {
    func test_A1_a_fresh_install_has_reports_off_and_the_section_sits_right_below_updates() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        XCTAssertFalse(rig.model.settings.crashReportsEnabled)
        XCTAssertFalse(rig.center.isEnabled)
        let source = try String(contentsOf: Diag.repoRoot.appendingPathComponent("Sources/AIDiskKeeperUI/Settings/GeneralSettingsView.swift"), encoding: .utf8)
        let lines = source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let i = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("UpdatesSettingsSection(") })
        XCTAssertTrue(lines[i + 1].hasPrefix("DiagnosticsSettingsSection(center:"))
        XCTAssertEqual(DiagnosticsCopy.section, "Crash reports")
    }

    func test_A3_off_and_never_on_nothing_is_registered_stored_or_created() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.center.start(environment: [:])
        XCTAssertEqual(rig.source.startCount, 0)
        XCTAssertFalse(rig.center.isListening)
        rig.center.receive([rig.crash(at: 10), rig.hang(at: 20)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.diagnosticsDir.path))
        XCTAssertEqual(rig.center.count, 0)
        XCTAssertTrue(Diag.names(in: rig.root).allSatisfy { $0 == "settings.json" })   // no AIDiskKeeper/Diagnostics folder
    }

    func test_A3_a_launch_with_reports_on_registers_once() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.model.setCrashReportsEnabled(true, now: rig.clock.value)
        rig.center.start(environment: [:])
        XCTAssertEqual(rig.source.startCount, 1)
        rig.center.start(environment: [:])
        XCTAssertEqual(rig.source.startCount, 1)
    }

    func test_A4_one_crash_is_one_entry_with_readable_fields() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        XCTAssertEqual(rig.source.startCount, 1)
        rig.center.receive([rig.crash(at: 10)])
        XCTAssertEqual(rig.center.count, 1)
        let r = try XCTUnwrap(rig.center.reports.first).report
        XCTAssertEqual(DiagnosticsCopy.kindTitle(r), "Crash")
        XCTAssertEqual(DiagnosticsCopy.osLine(r), "15.2 (24C101) · Mac15,3")
        XCTAssertEqual(r.appVersion, "1.1.0 (42)")
        XCTAssertEqual(r.summary.reason, "EXC_BAD_ACCESS (SIGSEGV)")
        XCTAssertEqual(DiagnosticsCopy.topFrame(r), "ScanEngine.measure(_:) + 212")
        XCTAssertFalse(DiagnosticsCopy.displayDate(r.date).isEmpty)
    }

    func test_A4_one_hang_is_one_entry_with_its_duration() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.hang(at: 10)])
        XCTAssertEqual(rig.center.count, 1)
        XCTAssertEqual(DiagnosticsCopy.kindTitle(try XCTUnwrap(rig.center.reports.first).report), "Hang · 2.4 s")
    }

    func test_A4_the_registered_source_feeds_the_center() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.source.handler?([rig.crash(at: 5)])
        XCTAssertEqual(rig.center.count, 1)
    }

    func test_B1_on_then_off_keep_then_diagnostic_nothing_new_is_written_and_old_stays() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10)])
        rig.center.setEnabled(false)
        XCTAssertEqual(rig.source.stopCount, 1)
        XCTAssertFalse(rig.center.isListening)
        let before = Diag.names(in: rig.diagnosticsDir)
        rig.center.receive([rig.crash(at: 20), rig.hang(at: 30)])
        XCTAssertEqual(Diag.names(in: rig.diagnosticsDir), before)
        XCTAssertEqual(rig.center.count, 1)
        XCTAssertEqual(rig.store.count(), 1)
    }

    func test_B2_the_cutoff_is_the_latest_enable_time() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        let t1 = rig.clock.value
        rig.enable()                                   // enabled at t1
        rig.clock.value = t1.addingTimeInterval(1_000)
        rig.center.setEnabled(false)
        rig.clock.value = t1.addingTimeInterval(5_000)
        rig.enable()                                   // enabled again at t2 = t1 + 5000
        XCTAssertEqual(rig.model.settings.crashReportsEnabledAt, t1.addingTimeInterval(5_000))
        rig.center.receive([RawDiagnosticPayload(begin: t1.addingTimeInterval(3_000), diagnostics: [   // between off and the second on
            RawDiagnostic(category: .crash, json: DiagRig.crashJSON(message: "x"))])])
        XCTAssertEqual(rig.center.count, 0)
        rig.center.receive([RawDiagnosticPayload(begin: t1.addingTimeInterval(5_000), diagnostics: [
            RawDiagnostic(category: .crash, json: DiagRig.crashJSON(message: "x"))])])
        XCTAssertEqual(rig.center.count, 1)
    }

    func test_B2_turning_on_while_already_on_does_not_move_the_cutoff() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        let t1 = rig.clock.value
        rig.enable()
        rig.clock.value = t1.addingTimeInterval(500)
        rig.model.setCrashReportsEnabled(true, now: rig.clock.value)
        XCTAssertEqual(rig.model.settings.crashReportsEnabledAt, t1)
    }

    func test_B3_off_with_delete_saved_empties_the_folder_and_enabling_again_shows_no_old_reports() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10), rig.hang(at: 11)])
        XCTAssertEqual(rig.center.count, 2)
        rig.center.setEnabled(false, deleteSaved: true)
        XCTAssertEqual(rig.center.count, 0)
        XCTAssertTrue((try? FileManager.default.contentsOfDirectory(atPath: rig.diagnosticsDir.path))?.isEmpty ?? true)
        rig.clock.value = rig.clock.value.addingTimeInterval(100)
        rig.enable()
        XCTAssertEqual(rig.center.count, 0)
    }

    func test_A11_delete_removes_one_and_delete_all_removes_everything() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10), rig.hang(at: 20), rig.crash(at: 30)])
        XCTAssertEqual(rig.center.count, 3)
        rig.center.delete(try XCTUnwrap(rig.center.reports.first))
        XCTAssertEqual(rig.center.count, 2)
        rig.center.deleteAll()
        XCTAssertEqual(rig.center.count, 0)
        XCTAssertEqual(rig.store.count(), 0)
    }

    func test_A11_turning_off_asks_only_when_something_is_saved() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        XCTAssertFalse(rig.center.needsTurnOffConfirmation)
        rig.center.receive([rig.crash(at: 10)])
        XCTAssertTrue(rig.center.needsTurnOffConfirmation)
        // The three answers: Cancel leaves everything on, Keep stops but keeps, Delete stops and removes.
        XCTAssertTrue(rig.center.isEnabled)
        rig.center.setEnabled(false)
        XCTAssertEqual(rig.center.count, 1)
        rig.center.setEnabled(false, deleteSaved: true)
        XCTAssertEqual(rig.center.count, 0)
    }

    func test_A11_the_three_answers_of_the_off_question_do_what_they_say() {
        for (answer, stillOn, saved) in [(DiagnosticsCenter.TurnOffAnswer.cancel, true, 1), (.keep, false, 1), (.deleteSaved, false, 0)] {
            let rig = DiagRig(); defer { rig.cleanUp() }
            rig.enable()
            rig.center.receive([rig.crash(at: 10)])
            rig.center.requestTurnOff()
            XCTAssertTrue(rig.center.askingTurnOff)
            XCTAssertTrue(rig.center.isEnabled, "the toggle stays on until the user answers")
            XCTAssertEqual(rig.source.stopCount, 0)
            rig.center.answerTurnOff(answer)
            XCTAssertFalse(rig.center.askingTurnOff)
            XCTAssertEqual(rig.center.isEnabled, stillOn)
            XCTAssertEqual(rig.center.isListening, stillOn)
            XCTAssertEqual(rig.center.count, saved)
            XCTAssertEqual(rig.store.count(), saved)
        }
    }

    func test_A11_turning_off_with_nothing_saved_does_not_ask() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.requestTurnOff()
        XCTAssertFalse(rig.center.askingTurnOff)
        XCTAssertFalse(rig.center.isEnabled)
    }

    func test_A11_the_off_dialog_has_delete_keep_and_cancel() throws {
        let source = try String(contentsOf: Diag.repoRoot.appendingPathComponent("Sources/AIDiskKeeperUI/Diagnostics/DiagnosticsSettingsSection.swift"), encoding: .utf8)
        for needle in ["offDelete", "offKeep", "DiagnosticsCopy.cancel", "role: .cancel", "answerTurnOff(.deleteSaved)"] {
            XCTAssertTrue(source.contains(needle), needle)
        }
        XCTAssertEqual(DiagnosticsCopy.offDelete, "Delete Saved Reports")
        XCTAssertEqual(DiagnosticsCopy.offKeep, "Keep Reports")
    }

    func test_B8_empty_list_review_is_disabled_but_nothing_breaks() {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        XCTAssertFalse(rig.center.canReview)
        XCTAssertEqual(DiagnosticsCopy.review(0), "Review reports (0)…")
        rig.center.deleteAll()
        rig.center.refresh()
        XCTAssertEqual(rig.center.count, 0)
        XCTAssertNil(rig.center.lastError)
    }

    #if DEBUG
    func test_D4_the_debug_fixture_arrives_after_enabling_and_still_obeys_the_cutoff() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        let file = rig.root.appendingPathComponent("fx.json")
        let crash = String(decoding: DiagRig.crashJSON(message: "x"), as: UTF8.self)
        try Data(#"{"payloads":[{"timeStampBegin":"now","crashDiagnostics":[\#(crash)],"hangDiagnostics":[{}]}, {"timeStampBegin":"2001-01-01T00:00:00Z","crashDiagnostics":[\#(crash)]}]}"#.utf8).write(to: file)
        rig.center.start(environment: [ "ADK_DIAG_FIXTURE": file.path ])
        XCTAssertEqual(rig.center.count, 0)             // off: nothing, even with the variable set (A3)
        XCTAssertEqual(rig.source.startCount, 0)
        rig.enable()
        XCTAssertEqual(rig.center.count, 2)             // the "now" payload (crash + hang); the 2001 one predates enabling
    }
    #endif

    // MARK: A9 / C3 Copy and Save

    func test_A9_copy_puts_exactly_the_stored_report_on_the_clipboard() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10)])
        let r = try XCTUnwrap(rig.center.reports.first)
        rig.center.copy(r)
        XCTAssertEqual(rig.pasted.value.count, 1)
        XCTAssertEqual(rig.pasted.value.first, try String(contentsOf: rig.diagnosticsDir.appendingPathComponent(r.fileName), encoding: .utf8))
    }

    func test_A9_save_writes_the_json_only_where_the_user_chose() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10)])
        let r = try XCTUnwrap(rig.center.reports.first)
        let chosen = rig.root.appendingPathComponent("picked/report.json")
        try FileManager.default.createDirectory(at: chosen.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertTrue(rig.center.save(r, to: chosen))
        XCTAssertEqual(try String(contentsOf: chosen, encoding: .utf8), r.rawJSON)
        XCTAssertEqual(Diag.names(in: chosen.deletingLastPathComponent()), ["report.json"])
        XCTAssertEqual(Diag.names(in: rig.diagnosticsDir).count, 1)   // nothing else was written next to the reports
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(contentsOf: chosen)))
    }

    func test_C3_save_to_an_unwritable_place_writes_nothing_and_reports_the_error() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10)])
        let r = try XCTUnwrap(rig.center.reports.first)
        let bad = rig.root.appendingPathComponent("no-such-folder/report.json")
        XCTAssertFalse(rig.center.save(r, to: bad))
        XCTAssertEqual(rig.center.lastError, DiagnosticsCopy.saveFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bad.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bad.deletingLastPathComponent().path))
    }

    func test_C3_a_cancelled_save_panel_writes_nothing_and_is_not_an_error() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10)])
        let r = try XCTUnwrap(rig.center.reports.first)
        var asked = 0
        XCTAssertFalse(rig.center.saveReport(r) { asked += 1; return nil })
        XCTAssertEqual(asked, 1)
        XCTAssertNil(rig.center.lastError)
        XCTAssertEqual(Diag.names(in: rig.root).filter { $0.hasSuffix(".json") && $0 != "settings.json" }, [])
        let url = rig.root.appendingPathComponent("chosen.json")
        XCTAssertTrue(rig.center.saveReport(r) { url })
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), r.rawJSON)
    }

    // MARK: A10 GitHub

    func test_A10_nothing_opens_until_confirmed_and_then_exactly_once_with_the_previewed_text() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10)])
        let r = try XCTUnwrap(rig.center.reports.first)
        let preview = rig.center.publicSummary(for: r)
        // Showing the preview, and cancelling it, opens nothing.
        XCTAssertTrue(rig.opened.value.isEmpty)
        XCTAssertFalse(preview.body.contains("callStackTree"))
        XCTAssertFalse(preview.body.contains("/"))
        XCTAssertTrue(preview.body.contains("[path removed]"))
        XCTAssertTrue(rig.opened.value.isEmpty)
        rig.center.openIssue(preview)   // the user pressed "Open in Browser"
        XCTAssertEqual(rig.opened.value.count, 1)
        let items = URLComponents(url: try XCTUnwrap(rig.opened.value.first), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first { $0.name == "title" }?.value, preview.title)
        XCTAssertEqual(items?.first { $0.name == "body" }?.value, preview.sentBody(truncatedMarker: DiagnosticsCopy.publicLabels.truncated))
    }

    func test_A10_cancel_opens_nothing_and_confirm_opens_once_with_the_preview_text() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10)])
        let r = try XCTUnwrap(rig.center.reports.first)
        rig.center.previewIssue(for: r)
        let shown = try XCTUnwrap(rig.center.issuePreview)
        rig.center.cancelIssuePreview()
        XCTAssertNil(rig.center.issuePreview)
        rig.center.confirmIssue()                     // nothing is pending any more
        XCTAssertTrue(rig.opened.value.isEmpty)
        rig.center.previewIssue(for: r)
        rig.center.confirmIssue()
        rig.center.confirmIssue()                     // a second confirm does nothing
        XCTAssertEqual(rig.opened.value.count, 1)
        let items = URLComponents(url: try XCTUnwrap(rig.opened.value.first), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first { $0.name == "body" }?.value, shown.sentBody(truncatedMarker: DiagnosticsCopy.publicLabels.truncated))
        XCTAssertEqual(items?.first { $0.name == "title" }?.value, shown.title)
        XCTAssertNil(rig.center.issuePreview)
    }

    func test_A10_the_public_warning_is_bold_and_the_preview_has_cancel_and_open() throws {
        let source = try String(contentsOf: Diag.repoRoot.appendingPathComponent("Sources/AIDiskKeeperUI/Diagnostics/DiagnosticReportsView.swift"), encoding: .utf8)
        let warning = try XCTUnwrap(source.range(of: "DiagnosticsCopy.ghWarning"))
        XCTAssertTrue(source[warning.lowerBound...].prefix(200).contains(".bold()"))
        XCTAssertTrue(source.contains("DiagnosticsCopy.ghOpen") && source.contains("DiagnosticsCopy.cancel"))
        XCTAssertEqual(DiagnosticsCopy.ghWarning, "GitHub issues are public. Anyone can read this text.")
    }

    func test_A10_the_exact_url_never_contains_a_path_even_when_the_message_has_one() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.enable()
        rig.center.receive([rig.crash(at: 10, message: "cannot open /Users/alice/Projects/client-x/a.txt and ~/Documents/x")])
        let r = try XCTUnwrap(rig.center.reports.first)
        rig.center.openIssue(rig.center.publicSummary(for: r))
        let url = try XCTUnwrap(rig.opened.value.first).absoluteString.removingPercentEncoding ?? ""
        for leak in ["alice", "client-x", "Projects", "Documents", "~"] { XCTAssertFalse(url.contains(leak), leak) }
    }

    // MARK: A12 no network

    func test_A12_the_whole_cycle_makes_no_network_request_and_creates_no_id() throws {
        CountingURLProtocol.count = 0
        URLProtocol.registerClass(CountingURLProtocol.self)
        defer { URLProtocol.unregisterClass(CountingURLProtocol.self) }
        let rig = DiagRig(); defer { rig.cleanUp() }
        rig.center.start(environment: [:])
        rig.enable()
        rig.center.receive([rig.crash(at: 10), rig.hang(at: 20)])
        let r = try XCTUnwrap(rig.center.reports.first)
        rig.center.copy(r)
        _ = rig.center.save(r, to: rig.root.appendingPathComponent("out.json"))
        let s = rig.center.publicSummary(for: r)
        _ = s.issueURL()
        rig.center.delete(r)
        rig.center.deleteAll()
        rig.center.setEnabled(false, deleteSaved: true)
        XCTAssertEqual(CountingURLProtocol.count, 0)
        // Only what the user asked for exists: settings.json and the saved file. No ID or other file anywhere.
        let files = (FileManager.default.enumerator(at: rig.root, includingPropertiesForKeys: [.isRegularFileKey])?.compactMap { $0 as? URL } ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }.map(\.lastPathComponent)
        XCTAssertEqual(files.filter { $0 != "settings.json" }, ["out.json"])
    }

    func test_A12_the_diagnostics_sources_contain_no_network_api() throws {
        let banned = ["URLSession", "URLRequest", "NWConnection", "CFNetwork", "socket(", "NSURLConnection", "NWPath", "WebSocket",
                      "identifierForVendor", "IOPlatformUUID", "hw.uuid", "CFStream", "Network."]
        let files = Diag.swiftFiles(under: "Sources/AIDiskKeeperUI/Diagnostics") + Diag.swiftFiles(under: "Sources/DiskKeeperCore/Diagnostics")
        XCTAssertGreaterThanOrEqual(files.count, 8)
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for b in banned { XCTAssertFalse(text.contains(b), "\(f.lastPathComponent) uses \(b)") }
            XCTAssertFalse(text.contains("import Network"), f.lastPathComponent)
        }
    }

    func test_A12_launch_never_looks_up_host_names_and_is_fast() throws {
        for f in Diag.swiftFiles(under: "Sources/AIDiskKeeperUI/Diagnostics") + Diag.swiftFiles(under: "Sources/DiskKeeperCore/Diagnostics") {
            let text = try String(contentsOf: f, encoding: .utf8)
            XCTAssertFalse(text.contains("Host.current()"), "\(f.lastPathComponent): Host.current() resolves names over the network")
            XCTAssertFalse(text.contains(".names"), f.lastPathComponent)
        }
        let rig = DiagRig(); defer { rig.cleanUp() }
        let start = Date()
        let model = SettingsModel(store: SettingsStore(fileURL: rig.root.appendingPathComponent("s2.json")), environment: rig.env,
                                  probe: { .unknown }, diagnosticSource: FakeDiagnosticSource())
        model.diagnostics.start(environment: [:])
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5, "SettingsModel.init + start must not block")
        let t = Date()
        let identity = Redactor.Identity.current(home: rig.env.home)
        XCTAssertLessThan(Date().timeIntervalSince(t), 0.5, "building the real identity must not block either")
        XCTAssertEqual(identity.userName, NSUserName())
    }

    // MARK: B7

    func test_B7_past_diagnostic_payloads_are_never_read() throws {
        for dir in ["Sources", "Package.swift"] {
            let base = Diag.repoRoot.appendingPathComponent(dir)
            let files = dir == "Sources" ? Diag.swiftFiles(under: "Sources") : [base]
            for f in files { XCTAssertFalse(try String(contentsOf: f, encoding: .utf8).contains("pastDiagnosticPayloads"), f.lastPathComponent) }
        }
    }

    func test_B7_the_metrickit_source_implements_only_the_diagnostic_callback() throws {
        let text = try String(contentsOf: Diag.repoRoot.appendingPathComponent("Sources/AIDiskKeeperUI/Diagnostics/DiagnosticSource.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("didReceive(_ payloads: [MXDiagnosticPayload])"))
        XCTAssertFalse(text.contains("[MXMetricPayload]"))
        XCTAssertFalse(text.contains("cpuExceptionDiagnostics") || text.contains("diskWriteExceptionDiagnostics"))
    }
}

final class CountingURLProtocol: URLProtocol {
    nonisolated(unsafe) static var count = 0
    override class func canInit(with request: URLRequest) -> Bool { count += 1; return false }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}
