import AppKit
import DiskKeeperCore
import SwiftUI

public struct CleanupResultView: View {
    let report: CleanupReport
    let environment: PathEnvironment
    let plan: CleanupPlan?
    let freeBefore: Int64?
    let onRescan: (() -> Void)?
    let onDone: (Set<ScanItem.ID>) -> Void
    /// False for static renders (snapshots): `ImageRenderer` draws nothing inside a `ScrollView`.
    var scrolls = true

    public init(report: CleanupReport, environment: PathEnvironment, plan: CleanupPlan? = nil, freeBefore: Int64? = nil,
                onRescan: (() -> Void)? = nil, onDone: @escaping (Set<ScanItem.ID>) -> Void) {
        self.report = report
        self.environment = environment
        self.plan = plan
        self.freeBefore = freeBefore
        self.onRescan = onRescan
        self.onDone = onDone
    }

    private var trashedIDs: Set<ScanItem.ID> { CleanupCoordinator.trashedIDs(in: report) }
    private func entry(_ r: CleanupItemResult) -> CleanupPlanEntry? { plan?.entries.first { $0.id == r.itemID } }
    private var ranCommands: Bool { report.results.contains { if case .ranCommand = $0.outcome { true } else { false } } }
    private var isCompressRun: Bool {
        report.results.contains { $0.action == .compress }
            || (plan?.entries.allSatisfy { $0.action == .compress } == true && plan?.entries.isEmpty == false)
    }
    private var failedCount: Int { report.results.filter { if case .failed = $0.outcome { true } else { false } }.count }
    private var skippedCount: Int { report.results.filter { if case .skipped = $0.outcome { true } else { false } }.count }

    private var title: String {
        if report.wasCancelled { return CleanupCopy.resultStopped }
        if failedCount > 0 || report.auditFailure != nil { return CleanupCopy.resultProblems }
        if allSkipped { return CleanupCopy.resultNothingCleaned }
        return CleanupCopy.resultComplete
    }
    private var summary: String {
        if isCompressRun {
            return LogArchiveCopy.resultSummaryArchived(items: trashedIDs.count, errors: failedCount, skipped: skippedCount)
        }
        return ranCommands
            ? CleanupCopy.resultSummaryCleaned(items: trashedIDs.count, errors: failedCount, skipped: skippedCount)
            : CleanupCopy.resultSummary(items: trashedIDs.count, errors: failedCount, skipped: skippedCount)
    }
    private var announcement: String { "\(title). \(Formatting.bytes(report.freedBytes)) \(summary)" }

    /// Every item was left alone: nothing was cleaned, so this is not a success.
    private var allSkipped: Bool { Self.allSkipped(report) }

    static func allSkipped(_ report: CleanupReport) -> Bool {
        !report.results.isEmpty && report.results.allSatisfy { if case .skipped = $0.outcome { true } else { false } }
    }

    /// A clean, non-cancelled run with no failures: the done state shows the success ring → tick.
    private var succeeded: Bool {
        !report.wasCancelled && failedCount == 0 && report.auditFailure == nil && !allSkipped
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: ADKTheme.Spacing.md) {
            HStack {
                if succeeded { AppleSuccessMark(active: scrolls) }
                else if allSkipped && !report.wasCancelled && report.auditFailure == nil {
                    Image(systemName: "exclamationmark.circle.fill").font(.title2).foregroundStyle(.adkReviewInk)
                        .accessibilityHidden(true)
                }
                Text(title).font(.title2.bold())
                Spacer()
                if isCompressRun {
                    Button(LogArchiveCopy.openArchiveFolder) {
                        let root = LogArchiver.archiveRootURL(environment: environment)
                        let target = FileManager.default.fileExists(atPath: root.path) ? root : root.deletingLastPathComponent()
                        NSWorkspace.shared.open(target)
                    }
                } else {
                    Button(CleanupCopy.openTrash) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: environment.home + "/.Trash"))
                    }
                }
                Button(CleanupCopy.showAuditLog) {
                    NSWorkspace.shared.activateFileViewerSelecting([AuditLog.defaultURL(environment: environment)])
                }
            }
            if report.auditFailure != nil { auditBanner }
            VStack(alignment: .leading, spacing: 2) {
                HeroNumberText(Formatting.bytes(report.freedBytes))
                Text(summary).foregroundStyle(.adkText2)
            }
            if let freeBefore {
                CleanupResultStrata(freeBefore: freeBefore, freed: report.freedBytes, animatesIn: scrolls)
            }
            Divider()
            rows
            HStack {
                Spacer()
                Button(CleanupCopy.done) { onDone(trashedIDs) }
                    .buttonStyle(ADKProminentButtonStyle())
            }
        }
        .padding(ADKTheme.Spacing.xl)
        .frame(minWidth: 560, minHeight: 360)
        .onAppear { AccessibilityNotification.Announcement(announcement).post() }
    }

    @ViewBuilder private var rows: some View {
        let list = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(report.results.enumerated()), id: \.offset) { index, r in
                resultRow(r).appleStaggeredAppear(index: index, active: scrolls)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if scrolls { ScrollView { list } } else { list; Spacer(minLength: 0) }
    }

    private var auditBanner: some View {
        HStack {
            Label(CleanupCopy.auditPaused, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.adkReviewInk)
            Spacer()
            Button(CleanupCopy.auditRevealFolder) {
                NSWorkspace.shared.activateFileViewerSelecting([AuditLog.defaultURL(environment: environment).deletingLastPathComponent()])
            }
        }
        .padding(8).background(.adkReviewSoft, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.sm))
    }

    private func outcomeText(_ r: CleanupItemResult) -> String {
        switch r.outcome {
        case .trashed:
            if let e = plan?.entries.first(where: { $0.id == r.itemID }), case .trashWorktree = e.item.cleanupMethod {
                return CleanupCopy.outcomePruned
            }
            return CleanupCopy.outcomeTrashed
        case .deleted: return CleanupCopy.outcomeTrashed
        case .archived(let p): return LogArchiveCopy.outcomeArchivedTo(CleanupPlanRow.displayPath(p, home: environment.home))
        case .ranCommand:
            if let item = entry(r)?.item, item.category == .worktree {
                return item.tool == .orca ? CleanupCopy.worktreeRemovedWithOrca : CleanupCopy.worktreeRemovedWithGit
            }
            return CleanupCopy.outcomeRanCommand(entry(r)?.item.tool.uiName ?? "")
        case .skipped(let b): return CleanupCopy.outcomeSkipped(b.map { CleanupCopy.sentence(for: $0) }.joined(separator: " "))
        case .failed(let e): return CleanupCopy.outcomeFailed(e)
        case .notAttempted:
            return report.auditFailure != nil ? CleanupCopy.stoppedByAudit : CleanupCopy.stoppedByUser
        }
    }

    private func resultRow(_ r: CleanupItemResult) -> some View {
        let step = CleanupNextStep.step(for: r.outcome)
        let bad: Bool = {
            switch r.outcome {
            case .trashed, .ranCommand, .archived: false
            default: true
            }
        }()
        let planned = entry(r)
        return HStack(alignment: .top, spacing: ADKTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                if let planned, planned.isToolCommand, let line = planned.commandLine {
                    Text(planned.item.uiDisplayName()).lineLimit(1)
                    CommandText(line, help: planned.commandHelp)
                } else {
                    Text(URL(fileURLWithPath: r.path).lastPathComponent).lineLimit(1)
                    PathText(CleanupPlanRow.displayPath(r.path, home: environment.home))
                }
                Text(outcomeText(r)).font(.caption).foregroundStyle(bad ? .adkReviewInk : .adkText3)
                if let step { nextStep(step, path: r.path) }
            }
            Spacer(minLength: 8)
            SizeText(r.bytes).foregroundStyle(bad ? .adkText3 : .adkText)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func nextStep(_ step: CleanupNextStep, path: String) -> some View {
        if let text = step.text {
            Text(text).font(.caption).foregroundStyle(.adkText2)
        } else if let title = step.buttonTitle {
            Button(title) { perform(step, path: path) }.adkPressable().font(.caption.weight(.semibold)).foregroundStyle(.adkAccent)
        }
    }

    private func perform(_ step: CleanupNextStep, path: String) {
        switch step {
        case .rescan:
            onRescan?()
            onDone(trashedIDs)
        case .openAppManagement:
            NSWorkspace.shared.open(SystemSettingsLinks.appManagement)
        case .revealInFinder:
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        default: break
        }
    }
}
