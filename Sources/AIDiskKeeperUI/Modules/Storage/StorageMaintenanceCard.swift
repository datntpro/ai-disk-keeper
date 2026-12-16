import DiskKeeperCore
import SwiftUI

/// Two fixed administrator commands, each behind a confirm sheet. The Pro badge is display only; usability is decided
/// here in the view (the model never imports the entitlement seam).
struct StorageMaintenanceCard: View {
    let model: MaintenanceModel

    private var sheetAction: Binding<MaintenanceAction?> {
        Binding(get: {
            switch model.phase {
            case .confirming(let a), .running(let a), .finished(let a, _), .auditUnavailable(let a): a
            case .idle: nil
            }
        }, set: { if $0 == nil { model.cancelConfirm(); model.dismissResult() } })
    }

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.md) {
                HStack {
                    Text(MaintenanceCopy.title).font(.headline)
                    ProBadge(.maintenanceActions, style: .full)
                }
                Text(MaintenanceCopy.intro).font(.caption).foregroundStyle(.adkText2)
                ForEach(MaintenanceAction.allCases, id: \.self) { row($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: sheetAction) { action in MaintenanceSheet(model: model, action: action) }
    }

    private func row(_ a: MaintenanceAction) -> some View {
        VStack(alignment: .leading, spacing: ADKTheme.Spacing.xs) {
            Text(MaintenanceCopy.name(a)).font(.subheadline.weight(.semibold))
            Text(MaintenanceCopy.about(a)).font(.caption).foregroundStyle(.adkText2)
            HStack {
                Button(MaintenanceCopy.run) { model.requestRun(a) }
                    .disabled(!model.canRun || model.isRunning || !Entitlements.isUsable(.maintenanceActions))
                Button(model.copied == a ? MaintenanceCopy.copied : MaintenanceCopy.copy) { model.copyCommand(a) }
            }
        }
    }
}

extension MaintenanceAction: Identifiable { public var id: String { rawValue } }

/// Confirm → running → result. The command shown is `action.copyCommand`, the same fixed string that runs.
private struct MaintenanceSheet: View {
    let model: MaintenanceModel
    let action: MaintenanceAction

    var body: some View {
        VStack(alignment: .leading, spacing: ADKTheme.Spacing.md) {
            Text(MaintenanceCopy.confirmTitle(action)).font(.title3.weight(.semibold))
            Text(MaintenanceCopy.about(action)).foregroundStyle(.adkText2).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(MaintenanceCopy.commandLabel).font(.caption).foregroundStyle(.adkText3)
                Text(verbatim: action.shellCommand).font(.callout.monospaced()).textSelection(.enabled)
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            }
            Text(MaintenanceCopy.passwordNote).font(.caption).foregroundStyle(.adkText2).fixedSize(horizontal: false, vertical: true)
            footer
        }
        .padding(ADKTheme.Spacing.lg)
        .frame(width: 460)
        .interactiveDismissDisabled(model.isRunning)
    }

    @ViewBuilder private var footer: some View {
        switch model.phase {
        case .confirming:
            HStack {
                Button(model.copied == action ? MaintenanceCopy.copied : MaintenanceCopy.copy) { model.copyCommand(action) }
                Spacer()
                Button(MaintenanceCopy.cancel) { model.cancelConfirm() }.keyboardShortcut(.cancelAction)
                Button(MaintenanceCopy.continueButton) { model.confirm() }.keyboardShortcut(.defaultAction)
            }
        case .running:
            HStack { ProgressView().controlSize(.small); Text(MaintenanceCopy.running).foregroundStyle(.adkText2) }
        case .finished(_, let outcome):
            result(text(outcome))
        case .auditUnavailable:
            result(MaintenanceCopy.auditUnavailable)
        case .idle:
            EmptyView()
        }
    }

    private func result(_ text: String) -> some View {
        HStack {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(MaintenanceCopy.close) { model.dismissResult() }.keyboardShortcut(.defaultAction)
        }
    }

    private func text(_ outcome: MaintenanceOutcome) -> String {
        switch outcome {
        case .succeeded: MaintenanceCopy.success(action)
        case .cancelled: MaintenanceCopy.cancelled
        case .timedOut: MaintenanceCopy.timedOut
        case .failed(let status, _): MaintenanceCopy.failed(status)
        }
    }
}
