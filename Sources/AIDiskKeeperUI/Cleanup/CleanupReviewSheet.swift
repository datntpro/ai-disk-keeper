import DiskKeeperCore
import SwiftUI

/// The dry run. The primary button answers ⌘⏎ only and focus starts on Cancel, so a stray Return can't confirm.
public struct CleanupReviewSheet: View {
    let plan: CleanupPlan
    let notice: CleanupFlowModel.Notice?
    let supportsCompress: Bool
    let selectedAction: CleanupAction
    let onSelectAction: ((CleanupAction) -> Void)?
    let onRecheck: () -> Void
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @Namespace private var focusNamespace
    /// False for static renders (snapshots): `ImageRenderer` draws nothing inside a `ScrollView`.
    var scrolls = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False until the staggered row entrance has finished, so Confirm can't be used while rows are hidden (#230).
    @State private var rowsRendered = false

    public init(plan: CleanupPlan, notice: CleanupFlowModel.Notice?,
                supportsCompress: Bool = false,
                selectedAction: CleanupAction = .trash,
                onSelectAction: ((CleanupAction) -> Void)? = nil,
                onRecheck: @escaping () -> Void,
                onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        self.plan = plan
        self.notice = notice
        self.supportsCompress = supportsCompress
        self.selectedAction = selectedAction
        self.onSelectAction = onSelectAction
        self.onRecheck = onRecheck
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    private var executable: [CleanupPlanEntry] { plan.executableEntries }

    private func runningAppID(_ e: CleanupPlanEntry) -> String? {
        for b in e.blockers { if case .appRunning(let id) = b { return id } }
        return nil
    }

    /// App-running entries first, then the others.
    private var blocked: [CleanupPlanEntry] {
        let all = plan.entries.filter { !$0.isExecutable }
        return all.filter { runningAppID($0) != nil } + all.filter { runningAppID($0) == nil }
    }

    /// The first blocked row of each running app carries the inline Re-check.
    private var recheckRowIDs: Set<ScanItem.ID> {
        var seen = Set<String>()
        var out = Set<ScanItem.ID>()
        for e in blocked { if let id = runningAppID(e), seen.insert(id).inserted { out.insert(e.id) } }
        return out
    }

    private var contextLine: String {
        let tools = Set(executable.map(\.item.tool))
        if tools.count == 1, let t = tools.first { return t.uiName }
        return CleanupCopy.several
    }

    /// Any item that goes to a Trash (home or an external volume's): its space returns only when emptied.
    private var trashesAnything: Bool {
        executable.contains { ReclaimEstimate.goesToTrash($0.action, $0.item) }
    }

    /// Row order for the staggered entrance: executable entries first (as grouped below), then blocked.
    private var staggerIndex: [ScanItem.ID: Int] {
        var map: [ScanItem.ID: Int] = [:]
        var i = 0
        for tool in tools {
            for e in executable where e.item.tool == tool { map[e.id] = i; i += 1 }
        }
        for e in blocked { map[e.id] = i; i += 1 }
        return map
    }

    private var toolEntries: [CleanupPlanEntry] { executable.filter(\.isToolCommand) }
    private var hasTools: Bool { !toolEntries.isEmpty }
    private var hasWorktrees: Bool { executable.contains { $0.item.category == .worktree } }
    private var toolNames: String {
        Array(Set(toolEntries.map(\.item.tool.uiName))).sorted().joined(separator: ", ")
    }

    private var tools: [ToolID] { Array(Set(executable.map(\.item.tool))).sorted { $0.uiName < $1.uiName } }
    private var isCompressPlan: Bool {
        !plan.entries.isEmpty && plan.entries.allSatisfy { $0.action == .compress }
    }
    private var estimatedArchiveTotal: Int64 {
        executable.reduce(0) { sum, entry in
            sum + (entry.estimatedArchiveBytes ?? Int64(Double(entry.item.sizeAllocated) * 0.3))
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: ADKTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(contextLine.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.adkText3)
                Text(isCompressPlan ? LogArchiveCopy.reviewTitle(plan.reclaimableBytes)
                     : (hasTools ? CleanupCopy.titleClean(plan.reclaimableBytes) : CleanupCopy.titleBytes(plan.reclaimableBytes)))
                    .font(.title2.bold())
                Text(isCompressPlan
                     ? LogArchiveCopy.reviewPreview(original: plan.reclaimableBytes, estimated: estimatedArchiveTotal)
                     : CleanupCopy.dryRun)
                    .foregroundStyle(.adkText2)
            }
            if supportsCompress, let onSelectAction {
                Picker(LogArchiveCopy.actionLabel, selection: Binding(
                    get: { selectedAction == .compress ? CleanupAction.compress : .trash },
                    set: { onSelectAction($0) }
                )) {
                    Text(LogArchiveCopy.actionTrash).tag(CleanupAction.trash)
                    Text(LogArchiveCopy.actionCompressOption).tag(CleanupAction.compress)
                }
                .pickerStyle(.radioGroup)
            }
            if notice == .refreshedBecauseExpired {
                Label(CleanupCopy.expiredNotice, systemImage: "arrow.clockwise")
                    .padding(8).background(.adkReviewSoft, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.sm))
            }
            if hasTools {
                Label(CleanupCopy.toolNotice(count: Formatting.count(toolEntries.count), tools: toolNames),
                      systemImage: "exclamationmark.triangle")
                    .padding(8).background(.adkReviewSoft, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.sm))
            }
            if hasWorktrees {
                HStack(alignment: .top, spacing: ADKTheme.Spacing.sm) {
                    Label(CleanupCopy.worktreeNotice, systemImage: "arrow.triangle.branch")
                    ProBadge(.reviewTierCleanup)
                }
                .padding(8).background(.adkReviewSoft, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.sm))
            }
            if executable.isEmpty {
                Label(StateCopy.allBlocked, systemImage: "slash.circle")
                    .font(.headline).foregroundStyle(.adkText2)
                    .padding(8).background(.adkReviewSoft, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.sm))
            }
            CleanupSummaryTrio(plan: plan)
            ReclaimLine(items: executable.map(\.item), trashes: trashesAnything)
            planList
            Divider()
            Text(isCompressPlan ? LogArchiveCopy.reviewFooterNote : CleanupCopy.footerNote)
                .font(.caption).foregroundStyle(.adkText3)
            HStack {
                Button(CleanupCopy.cancel, role: .cancel, action: onCancel)
                    .keyboardShortcut(CleanupSheetKeys.cancel)
                    .prefersDefaultFocus(CleanupSheetKeys.defaultFocus == .cancel, in: focusNamespace)
                Button(CleanupCopy.recheck, action: onRecheck)
                Spacer()
                validity
                Button(isCompressPlan ? LogArchiveCopy.confirm(plan.reclaimableBytes)
                       : (hasTools ? CleanupCopy.confirmClean(plan.reclaimableBytes) : CleanupCopy.confirm(plan.reclaimableBytes)),
                       action: onConfirm)
                    .keyboardShortcut(CleanupSheetKeys.confirm)
                    .buttonStyle(ADKProminentButtonStyle())
                    .disabled(executable.isEmpty || !(rowsRendered || reduceMotion || !scrolls))
            }
            .focusScope(focusNamespace)
        }
        .padding(ADKTheme.Spacing.xl)
        .frame(minWidth: 600, idealWidth: 680, minHeight: 460)
        .modifier(FormSizing())
        .appleSheetEntrance(active: scrolls)
        .task {
            guard scrolls, !reduceMotion else { return }
            try? await Task.sleep(nanoseconds: UInt64(AppleMotion.rowEntranceTotal * 1_000_000_000))
            rowsRendered = true
        }
    }

    @ViewBuilder private var planList: some View {
        let order = staggerIndex
        let list = VStack(alignment: .leading, spacing: 0) {
            ForEach(tools, id: \.self) { tool in
                Text(tool.uiName).font(.subheadline.weight(.semibold)).foregroundStyle(.adkText2)
                    .padding(.top, 8).padding(.bottom, 2)
                ForEach(executable.filter { $0.item.tool == tool }) {
                    CleanupPlanRow(entry: $0).appleStaggeredAppear(index: order[$0.id] ?? 0, active: scrolls)
                }
            }
            if !blocked.isEmpty {
                Divider().padding(.vertical, 8)
                ForEach(blocked) { e in
                    CleanupPlanRow(entry: e, onRecheck: recheckRowIDs.contains(e.id) ? onRecheck : nil)
                        .appleStaggeredAppear(index: order[e.id] ?? 0, active: scrolls)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if scrolls { ScrollView { list } } else { list; Spacer(minLength: 0) }
    }

    private var validity: some View {
        let parts = CleanupCopy.planValidParts
        let end = plan.createdAt.addingTimeInterval(15 * 60)
        let range = plan.createdAt...max(end, plan.createdAt)
        return HStack(spacing: 0) {
            Text(verbatim: parts.before)
            Text(timerInterval: range, countsDown: true).monospacedDigit()
            Text(verbatim: parts.after)
        }
        .font(.caption).foregroundStyle(.adkText3)
    }
}

private struct FormSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.presentationSizing(.form) } else { content }
    }
}
