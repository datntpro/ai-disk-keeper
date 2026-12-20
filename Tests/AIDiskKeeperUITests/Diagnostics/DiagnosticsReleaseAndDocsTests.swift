import AppKit
import DiskKeeperCore
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

final class DiagnosticsSourceScanTests: XCTestCase {
    /// D4: `ADK_DIAG_FIXTURE` and everything that reads it exist only inside `#if DEBUG`, so a Release binary has no
    /// such string (the `strings` check on a real Release build is `scripts/qa/M2-release-strings.sh`).
    func test_D4_the_fixture_variable_and_loader_appear_only_inside_debug_blocks() throws {
        var sawVariable = false
        for file in Diag.swiftFiles(under: "Sources") {
            var depth = 0   // nesting of `#if` blocks; debugDepth > 0 means inside `#if DEBUG`
            var debugDepth = 0
            var stack: [Bool] = []
            for (n, raw) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#if ") { stack.append(line == "#if DEBUG"); depth += 1; if line == "#if DEBUG" { debugDepth += 1 }; continue }
                if line.hasPrefix("#endif") { if stack.popLast() == true { debugDepth -= 1 }; depth -= 1; continue }
                if line.hasPrefix("#else") { if stack.last == true { stack[stack.count - 1] = false; debugDepth -= 1 }; continue }
                if line.hasPrefix("//") { continue }
                for token in ["ADK_DIAG_FIXTURE", "DiagnosticFixture"] where line.contains(token) {
                    sawVariable = true
                    XCTAssertGreaterThan(debugDepth, 0, "\(file.lastPathComponent):\(n + 1) uses \(token) outside #if DEBUG")
                }
            }
        }
        XCTAssertTrue(sawVariable)
    }

    func test_D4_the_fixture_file_is_wrapped_whole_in_if_debug() throws {
        let lines = try Diag.text("Sources/AIDiskKeeperUI/Diagnostics/DiagnosticFixture.swift").split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "#if DEBUG")
        XCTAssertEqual(lines.last, "#endif")
    }

    #if DEBUG
    func test_D4_a_debug_build_reads_the_fixture_and_feeds_the_same_path() throws {
        let json = #"{"payloads":[{"timeStampBegin":"2026-12-18T07:02:11Z","crashDiagnostics":[{"diagnosticMetaData":{"signal":11}}],"hangDiagnostics":[{}],"cpuExceptionDiagnostics":[{}]}]}"#
        let payloads = DiagnosticFixture.parse(Data(json.utf8))
        XCTAssertEqual(payloads.count, 1)
        XCTAssertEqual(payloads[0].diagnostics.map(\.category), [.crash, .hang, .cpuException])
        XCTAssertNil(DiagnosticFixture.load(environment: [:]))
        XCTAssertEqual(DiagnosticFixture.parse(Data(#"{"payloads":[{"timeStampBegin":"now","crashDiagnostics":[{}]}]}"#.utf8), now: Date(timeIntervalSince1970: 5))[0].begin,
                       Date(timeIntervalSince1970: 5))
    }
    #endif

    func test_D4_the_release_strings_script_checks_the_variable_is_absent() throws {
        let script = try Diag.text("scripts/qa/M2-release-strings.sh")
        XCTAssertTrue(script.contains("ADK_DIAG_FIXTURE"))
        XCTAssertTrue(script.contains("-c release"))
    }

    /// A15: no analytics or crash SDK was added.
    func test_A15_no_new_dependency_was_added() throws {
        let resolved = try Diag.text("Package.resolved")
        let identities = resolved.components(separatedBy: "\"identity\" : \"").dropFirst().map { String($0.prefix { $0 != "\"" }) }
        XCTAssertEqual(identities, ["sparkle"])
        let manifest = try Diag.text("Package.swift")
        XCTAssertEqual(manifest.components(separatedBy: ".package(").count - 1, 1)
        for name in ["Sentry", "Crashlytics", "Firebase", "Bugsnag", "PLCrashReporter", "Mixpanel", "Amplitude", "PostHog", "TelemetryDeck"] {
            XCTAssertFalse(manifest.contains(name), name)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: Diag.repoRoot.appendingPathComponent("Podfile").path))
    }

    /// A13: every new string has a real Vietnamese translation next to its English one.
    func test_A13_every_diagnostics_string_has_en_and_vi() throws {
        let data = try Data(contentsOf: Diag.repoRoot.appendingPathComponent("Sources/AIDiskKeeperUI/Resources/Localizable.xcstrings"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        let keys = strings.keys.filter { $0.hasPrefix("diagnostics.") }
        XCTAssertGreaterThanOrEqual(keys.count, 45)
        let sameInBoth: Set<String> = ["diagnostics.detail.macos", "diagnostics.public.macos", "diagnostics.public.app", "diagnostics.public.seconds"]
        func value(_ lang: String, _ entry: [String: Any]) -> String? {
            let loc = (entry["localizations"] as? [String: Any])?[lang] as? [String: Any]
            if let v = (loc?["stringUnit"] as? [String: Any])?["value"] as? String { return v }
            let other = (((loc?["variations"] as? [String: Any])?["plural"] as? [String: Any])?["other"] as? [String: Any])
            return (other?["stringUnit"] as? [String: Any])?["value"] as? String
        }
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any])
            let vi = try XCTUnwrap(value("vi", entry), "\(key) has no vi")
            XCTAssertFalse(vi.isEmpty, key)
            if let en = value("en", entry), !sameInBoth.contains(key) { XCTAssertNotEqual(vi, en, "\(key) left in English") }
        }
        let viSource = try Diag.text("scripts/l10n/M2.vi.py")
        for key in keys where !viSource.contains("\"\(key)\"") { XCTFail("\(key) missing from scripts/l10n/M2.vi.py") }
    }

    /// A14: PRIVACY.md covers the feature in English and Vietnamese and its date moved.
    func test_A14_privacy_covers_the_feature_in_en_and_vi() throws {
        let text = try Diag.text("PRIVACY.md")
        let enStart = try XCTUnwrap(text.range(of: "### Crash and hang reports (macOS, optional)"))
        let viStart = try XCTUnwrap(text.range(of: "### Báo cáo sự cố (macOS, tùy chọn)"))
        let en = String(text[enStart.lowerBound..<(text.range(of: "### Permissions", range: enStart.lowerBound..<text.endIndex)?.lowerBound ?? text.endIndex)])
        let vi = String(text[viStart.lowerBound..<(text.range(of: "### Quyền truy cập", range: viStart.lowerBound..<text.endIndex)?.lowerBound ?? text.endIndex)])
        for needle in ["Off by default", "only on your Mac", "Application Support/AIDiskKeeper/Diagnostics", "readable only by you", "no network code",
                       "user name", "computer name", "home folder", "20 reports", "2 MB", "90 days", "switch the toggle off", "Delete All", "public",
                       "Copy", "Save to File", "first day", "MetricKit"] {
            XCTAssertTrue(en.contains(needle), "en: \(needle)")
        }
        for needle in ["Mặc định tắt", "chỉ lưu trên máy", "Application Support/AIDiskKeeper/Diagnostics", "chỉ bạn đọc được", "không chứa mã kết nối mạng",
                       "tên người dùng", "tên máy", "thư mục người dùng", "20 báo cáo", "2 MB", "90 ngày", "tắt công tắc", "Xóa tất cả", "công khai",
                       "Sao chép", "Lưu ra tệp", "ngày đầu", "MetricKit"] {
            XCTAssertTrue(vi.localizedCaseInsensitiveContains(needle), "vi: \(needle)")
        }
        XCTAssertTrue(text.contains("no crash-reporting SDK"))
        XCTAssertFalse(text.contains("Last updated / Cập nhật lần cuối: 2026-12-18"))
        XCTAssertTrue(text.contains("Last updated / Cập nhật lần cuối: 2026-12-"))
    }
}

/// B12: the section, the review sheet and the GitHub preview lay out inside their width in en/vi and light/dark.
/// Only the width is fixed; the height is whatever the content asks for, so wrapped text that no longer fits shows
/// up as a wider or taller fitting size rather than being hidden by a fixed frame.
@MainActor
final class DiagnosticsRenderTests: XCTestCase {
    private func layout(_ view: some View, width: CGFloat, dark: Bool, name: String, language: AppLanguage) throws -> CGSize {
        let host = NSHostingView(rootView: view.frame(width: width))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 2000)
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        XCTAssertLessThanOrEqual(size.width, width + 0.5, "\(name) \(language) dark=\(dark) is wider than its window")
        XCTAssertGreaterThan(size.height, 40, "\(name) \(language) dark=\(dark) collapsed")
        XCTAssertLessThan(size.height, 1500, "\(name) \(language) dark=\(dark) is absurdly tall")
        if let dir = ProcessInfo.processInfo.environment["ADK_SNAPSHOT_DIR"] {
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(language)-\(dark ? "dark" : "light").png"))
        }
        return size
    }

    func test_B12_settings_section_sheet_and_preview_fit_in_both_languages_and_appearances() throws {
        var settingsHeight: [AppLanguage: CGFloat] = [:]
        for language in [AppLanguage.en, .vi] {
            L10n.apply(language)
            defer { L10n.apply(.en) }
            let rig = DiagRig(); defer { rig.cleanUp() }
            rig.enable()
            rig.center.receive([rig.crash(at: 10), rig.hang(at: 20), rig.crash(at: 30)])
            for dark in [false, true] {
                let section = try layout(Form { DiagnosticsSettingsSection(center: rig.center) }.formStyle(.grouped), width: 560,
                                         dark: dark, name: "diag-settings", language: language)
                settingsHeight[language] = section.height
                _ = try layout(DiagnosticReportsView(center: rig.center), width: 640, dark: dark, name: "diag-sheet", language: language)
                let summary = rig.center.publicSummary(for: try XCTUnwrap(rig.center.reports.first))
                _ = try layout(GitHubPreview(summary: summary, cancel: {}, open: {}).padding(16), width: 640, dark: dark,
                               name: "diag-github", language: language)
            }
        }
        // The longer Vietnamese note wraps to at least as many lines as the English one: nothing is cut to fit.
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(settingsHeight[.vi]), try XCTUnwrap(settingsHeight[.en]) - 1)
    }

    func test_B12_the_settings_note_needs_more_height_in_a_narrower_window() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        let wide = try layout(Form { DiagnosticsSettingsSection(center: rig.center) }.formStyle(.grouped), width: 700, dark: false, name: "w", language: .en)
        let narrow = try layout(Form { DiagnosticsSettingsSection(center: rig.center) }.formStyle(.grouped), width: 420, dark: false, name: "n", language: .en)
        XCTAssertGreaterThan(narrow.height, wide.height, "the note must wrap, not be clipped")
    }

    func test_B8_the_review_sheet_renders_with_no_reports() throws {
        let rig = DiagRig(); defer { rig.cleanUp() }
        _ = try layout(DiagnosticReportsView(center: rig.center), width: 640, dark: false, name: "diag-sheet-empty", language: .en)
    }
}
