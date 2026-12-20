import AppKit
import DiskKeeperCore
import Foundation
import Observation

/// Crash and hang reports, end to end. Off by default. While off the center is not registered with MetricKit and
/// nothing is written. Reports leave the Mac only when the user chooses Copy, Save to File… or Open GitHub Issue….
///
/// Privacy contract (PRIVACY.md): no network code here at all. The only "send" is handing a URL to the browser after
/// the user has seen the exact public text and confirmed it.
@MainActor @Observable
public final class DiagnosticsCenter {
    public private(set) var reports: [StoredDiagnostic] = []
    /// A short message for the last failed user action (Save to File…); nil otherwise.
    public private(set) var lastError: String?

    @ObservationIgnored private weak var settings: SettingsModel?
    @ObservationIgnored private let store: ReportStore
    @ObservationIgnored private let source: DiagnosticSource
    /// Built when the first diagnostic arrives, never at launch (looking up the user and machine names costs time).
    @ObservationIgnored private let makeRedactor: () -> Redactor
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let opener: (URL) -> Void
    @ObservationIgnored private let pasteboard: (String) -> Void
    @ObservationIgnored private var registered = false
    @ObservationIgnored private var started = false
    #if DEBUG
    @ObservationIgnored private var fixture: Data?
    #endif

    init(settings: SettingsModel, store: ReportStore, source: DiagnosticSource, redactor: @escaping () -> Redactor,
         clock: @escaping () -> Date = { Date() },
         opener: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         pasteboard: @escaping (String) -> Void = { text in
             NSPasteboard.general.clearContents()
             NSPasteboard.general.setString(text, forType: .string)
         }) {
        self.settings = settings
        self.store = store
        self.source = source
        self.makeRedactor = redactor
        self.clock = clock
        self.opener = opener
        self.pasteboard = pasteboard
    }

    public var isEnabled: Bool { settings?.settings.crashReportsEnabled ?? false }
    public var count: Int { reports.count }
    public var canReview: Bool { !reports.isEmpty }
    /// Turning off asks Delete / Keep / Cancel only when there is something saved.
    public var needsTurnOffConfirmation: Bool { !reports.isEmpty }
    /// Whether the center is currently registered with MetricKit (only while on).
    var isListening: Bool { registered }
    var reportsDirectory: URL { store.directory }

    /// Called once at launch. Registers with MetricKit only when the user has turned reports on.
    public func start(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard !started else { return }
        started = true
        #if DEBUG
        fixture = DiagnosticFixture.load(environment: environment)
        #endif
        refresh()
        if isEnabled { listen() }
    }

    public func refresh() { reports = store.list() }

    /// The user flipped the toggle. Turning on stamps the enable time (the cutoff); turning off stops listening and,
    /// when asked, deletes every saved report.
    public func setEnabled(_ on: Bool, deleteSaved: Bool = false) {
        guard let settings else { return }
        if on {
            settings.setCrashReportsEnabled(true, now: clock())
            guard settings.settings.crashReportsEnabled else { return }
            listen()
        } else {
            settings.setCrashReportsEnabled(false, now: clock())
            unlisten()
            if deleteSaved { store.deleteAll() }
        }
        refresh()
    }

    private func listen() {
        guard !registered else { return }
        registered = true
        source.start { [weak self] payloads in self?.receive(payloads) }
        #if DEBUG
        if let fixture { receive(DiagnosticFixture.parse(fixture, now: clock())) }
        #endif
    }

    private func unlisten() {
        guard registered else { return }
        registered = false
        source.stop()
    }

    /// Diagnostics from MetricKit. Ignored unless reports are on; anything that began before the latest enable time is dropped.
    func receive(_ payloads: [RawDiagnosticPayload]) {
        guard let settings, settings.settings.crashReportsEnabled, let enabledAt = settings.settings.crashReportsEnabledAt else { return }
        DiagnosticIngest.ingest(payloads, enabledAt: enabledAt, redactor: makeRedactor(), store: store)
        refresh()
    }

    // MARK: Review actions

    public func delete(_ report: StoredDiagnostic) {
        store.delete(report.fileName)
        refresh()
    }

    public func deleteAll() {
        store.deleteAll()
        refresh()
    }

    /// What Copy puts on the clipboard and Save to File… writes: the report exactly as stored.
    public func copy(_ report: StoredDiagnostic) { pasteboard(report.rawJSON) }

    /// Writes the report JSON to `url` (chosen by the user). On failure nothing is left behind and `lastError` is set.
    @discardableResult
    public func save(_ report: StoredDiagnostic, to url: URL) -> Bool {
        lastError = nil
        do {
            try Data(report.rawJSON.utf8).write(to: url, options: .atomic)
            return true
        } catch {
            lastError = DiagnosticsCopy.saveFailed
            return false
        }
    }

    func clearError() { lastError = nil }

    /// Save to File…: `chooseURL` is the save panel; a cancelled panel (nil) writes nothing and is not an error.
    @discardableResult
    func saveReport(_ report: StoredDiagnostic, chooseURL: () -> URL?) -> Bool {
        guard let url = chooseURL() else { return false }
        return save(report, to: url)
    }

    // MARK: GitHub issue flow: preview, then confirm or cancel

    /// The exact public text being previewed; nothing opens until `confirmIssue()`.
    public internal(set) var issuePreview: PublicSummary?

    func previewIssue(for report: StoredDiagnostic) { issuePreview = publicSummary(for: report) }
    func cancelIssuePreview() { issuePreview = nil }
    func confirmIssue() {
        guard let p = issuePreview else { return }
        issuePreview = nil
        openIssue(p)
    }

    // MARK: Turning off

    public enum TurnOffAnswer { case deleteSaved, keep, cancel }
    /// True while the Delete / Keep / Cancel question is on screen.
    public var askingTurnOff = false

    /// The toggle was switched off: ask when there are saved reports, otherwise just turn off.
    func requestTurnOff() {
        if needsTurnOffConfirmation { askingTurnOff = true } else { setEnabled(false) }
    }

    func answerTurnOff(_ answer: TurnOffAnswer) {
        askingTurnOff = false
        switch answer {
        case .deleteSaved: setEnabled(false, deleteSaved: true)
        case .keep: setEnabled(false)
        case .cancel: break   // stays on
        }
    }

    /// The text that would be sent to GitHub; shown to the user before anything opens.
    func publicSummary(for report: StoredDiagnostic) -> PublicSummary {
        PublicSummary(report: report.report, labels: DiagnosticsCopy.publicLabels)
    }

    /// Opens the browser once with exactly what the preview showed. Only called after the user confirms.
    func openIssue(_ summary: PublicSummary) {
        opener(summary.issueURL(truncatedMarker: DiagnosticsCopy.publicLabels.truncated))
    }
}
