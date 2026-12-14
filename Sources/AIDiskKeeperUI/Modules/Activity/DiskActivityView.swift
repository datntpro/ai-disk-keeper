import DiskKeeperCore
import SwiftUI

struct DiskActivityView: View {
    let model: DiskActivityModel
    var control: ProcessControlModel?

    var body: some View {
        Group {
            if let snap = model.snapshot, !model.isCollecting {
                ScrollView {
                    VStack(alignment: .leading, spacing: ADKTheme.Spacing.lg) {
                        Text(DiskActivityCopy.title).font(.headline)
                        header(snap)
                        if let control, !control.state.paused.isEmpty { pausedSection(control) }
                        // Processes first: the other lists gain and lose rows every sample, which would move the menus.
                        processTable(snap)
                        worktreeTable(snap)
                        agentTable(snap)
                        if snap.processes.contains(where: { $0.kind == .spotlight || $0.kind == .defender }) {
                            Label(DiskActivityCopy.spotlightNote, systemImage: "info.circle")
                                .font(.callout).foregroundStyle(.adkText2)
                        }
                    }
                    .padding(ADKTheme.Spacing.lg)
                }
            } else {
                StateView(kind: .progress(nil), symbol: "internaldrive", title: DiskActivityCopy.emptyTitle,
                          message: DiskActivityCopy.emptyMessage)
            }
        }
        .onAppear { model.setModuleVisible(true) }
        .onDisappear { model.setModuleVisible(false) }
    }

    private func header(_ snap: HostLoadSnapshot) -> some View {
        let now = SystemMonitorModel.defaultClock()
        return SectionCard {
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) {
                if let disk = snap.disk {
                    HStack(alignment: .firstTextBaseline, spacing: ADKTheme.Spacing.lg) {
                        stat(DiskActivityCopy.diskWrites, MonitorFormatting.rate(disk.writeBytesPerSec, units: .bytes))
                        stat(DiskActivityCopy.diskReads, MonitorFormatting.rate(disk.readBytesPerSec, units: .bytes))
                        stat(DiskActivityCopy.busy, MonitorFormatting.percent(disk.busyFraction))
                        Spacer()
                    }
                    Sparkline(samples: model.writeHistory.window(DiskActivityModel.historyWindow, now: now), now: now,
                              window: DiskActivityModel.historyWindow, yMax: nil, floor: 1_000_000, gap: 30, height: 40)
                    if let other = snap.unattributedWriteBytesPerSec {
                        Text(verbatim: "\(DiskActivityCopy.other): \(MonitorFormatting.rate(other, units: .bytes))")
                            .font(.caption).foregroundStyle(.adkText2)
                    }
                } else {
                    Text(DiskActivityCopy.unavailable).foregroundStyle(.adkText2)
                }
                Text(DiskActivityCopy.load(String(format: "%.1f", snap.loadAverage.0), snap.cpuCount))
                    .font(.caption).foregroundStyle(.adkText3)
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.adkText2)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    // Not `Table`: inside this scroll view it needs an explicit height, and any "rows × row height" guess clips rows
    // when the OS draws them taller (macOS 26), hiding the process actions menu. These lists size themselves.
    private func worktreeTable(_ snap: HostLoadSnapshot) -> some View {
        section(DiskActivityCopy.byWorktree) { WorktreeIOList(rows: snap.byWorktree) }
    }

    private func agentTable(_ snap: HostLoadSnapshot) -> some View {
        section(DiskActivityCopy.byAgent) { AgentIOList(rows: snap.byAgent) }
    }

    private func processTable(_ snap: HostLoadSnapshot) -> some View {
        section(DiskActivityCopy.topProcesses) { ProcessIOList(rows: snap.processes, control: control) }
    }

    /// Paused processes have no disk activity, so they would vanish from the table above: list them here.
    private func pausedSection(_ control: ProcessControlModel) -> some View {
        section(ProcessControlCopy.pausedSection) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(control.state.paused, id: \.key) { entry in
                    HStack {
                        Text(verbatim: "\(entry.name) (\(entry.pid))").lineLimit(1)
                        Text(ProcessControlCopy.chipPaused(ProcessControlModel.remaining(until: entry.resumeAt)))
                            .font(.caption).foregroundStyle(.adkReviewInk)
                        Spacer()
                        Button(ProcessControlCopy.resume) { Task { await control.resume(entry) } }
                    }
                }
                Button(ProcessControlCopy.resumeAll) { Task { await control.resumeAll() } }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) {
            Text(title).font(.headline)
            content()
        }
    }
}
