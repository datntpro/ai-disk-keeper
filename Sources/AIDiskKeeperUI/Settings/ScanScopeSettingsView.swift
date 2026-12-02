import DiskKeeperCore
import SwiftUI
import UniformTypeIdentifiers

struct ScanScopeSettingsView: View {
    let model: SettingsModel
    @State private var importing: Target?
    private enum Target { case excluded, project }

    var body: some View {
        Form {
            list(loc("settings.scope.excluded.title", "Excluded folders"), paths: model.settings.excludedPaths, kind: loc("settings.scope.excluded.kind", "excluded folder"),
                 help: loc("settings.scope.excluded.help", "Anything inside these folders, and any item that contains them, is never shown or cleaned."),
                 add: { importing = .excluded }, remove: model.removeExcludedPath)
            list(loc("settings.scope.projects.title", "Project folders"), paths: model.settings.projectRoots, kind: loc("settings.scope.projects.kind", "project folder"),
                 help: loc("settings.scope.projects.help", "Where AI Disk Keeper looks for projects and worktrees (used by worktree and build-artifact scanning)."),
                 add: { importing = .project }, remove: model.removeProjectRoot)
            WorktreeSettingsSection(model: model)
            HStack {
                Button(loc("settings.scope.reset", "Reset to defaults")) { model.resetScopeToDefaults() }
                Spacer()
                Text(loc("settings.changesApplyNextScan", "Changes apply to the next scan.")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.trailing)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }),
                      allowedContentTypes: [.folder]) { result in
            let target = importing
            importing = nil
            guard case .success(let url) = result else { return }
            if target == .excluded { model.addExcludedPath(url) } else { model.addProjectRoot(url) }
        }
    }

    private func list(_ title: String, paths: [String], kind: String, help: String,
                      add: @escaping () -> Void, remove: @escaping (String) -> Void) -> some View {
        Section {
            List(paths, id: \.self) { path in
                HStack {
                    Text(path).lineLimit(1).truncationMode(.middle).help(path)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { remove(path) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(loc("settings.scope.remove.a11y", "Remove \(kind) \(path)"))
                }
            }
            .frame(minHeight: 70)
            HStack(alignment: .firstTextBaseline) {
                Button(action: add) { Image(systemName: "plus") }.accessibilityLabel(loc("settings.scope.add.a11y", "Add \(kind)"))
                Text(help).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } header: { Text(title).font(.headline) }
    }
}

/// Idle threshold and the GitHub CLI opt-in for the worktree inventory.
struct WorktreeSettingsSection: View {
    let model: SettingsModel
    @State private var consent: GitHubConsentModel?

    var body: some View {
        // Rows are direct Section children (like HostStatusSettingsSection), so they align with the section
        // header and the other sections. Wrapping them in a VStack or a label-less LabeledContent pushed the
        // whole block into the Form's leading label column, left of everything else (#158).
        Section {
            HStack(alignment: .firstTextBaseline) {
                Text(WorktreeCopy.settingsIdle).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Text(WorktreeCopy.hours(model.settings.worktreeIdleHours)).monospacedDigit().foregroundStyle(.secondary)
                Stepper(value: Binding(get: { model.settings.worktreeIdleHours }, set: { model.setWorktreeIdleHours($0) }),
                        in: AppSettings.worktreeIdleHoursRange) { EmptyView() }
                    .labelsHidden()
            }
            Text(WorktreeCopy.settingsIdleHelp).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let consent {
                // Label and switch in one row (the label wraps instead of clipping); help sits below, full width.
                Toggle(isOn: Binding(get: { consent.isOn }, set: { consent.request($0) })) {
                    Text(WorktreeCopy.ghToggle).fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.switch).controlSize(.small)
                .help(WorktreeCopy.ghToggleHelp)
                Text(WorktreeCopy.ghToggleHelp).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .sheet(isPresented: Bindable(consent).isSheetShown) { GitHubConsentSheet(consent: consent) }
            }
        } header: { Text(WorktreeCopy.settingsTitle).font(.headline) }
        .onAppear {
            guard consent == nil else { return }
            let settings = model
            consent = GitHubConsentModel(isOn: { settings.settings.useGitHubCLIForPRs }, store: .defaults(),
                                         apply: { settings.setUseGitHubCLIForPRs($0) })
        }
    }
}
