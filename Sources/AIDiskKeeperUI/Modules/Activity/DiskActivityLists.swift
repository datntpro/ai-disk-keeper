import DiskKeeperCore
import SwiftUI

// The Disk activity breakdowns as plain rows. Their height comes from their content (no row-height assumption) and
// the page scrolls. Name columns are flexible and truncate; number columns and the actions menu have a fixed width,
// so the menu stays on screen at the narrowest window.

private let rateWidth: CGFloat = 66
private let countWidth: CGFloat = 62
private let actionsWidth: CGFloat = 28
private let scrollGutter: CGFloat = 12

struct WorktreeIOList: View {
    let rows: [WorktreeIO]

    var body: some View {
        IOList(rows: rows) {
            IOHeader(DiskActivityCopy.colWorktree)
            IOHeader(DiskActivityCopy.colWrites, width: rateWidth)
            IOHeader(DiskActivityCopy.colReads, width: rateWidth)
            IOHeader(DiskActivityCopy.colProcesses, width: countWidth)
            IOHeader(DiskActivityCopy.colAgents)
        } row: { r in
            IOText(r.worktree.displayName).help(r.worktree.root)
            IORate(DiskActivityCopy.colWrites, r.writeBytesPerSec)
            IORate(DiskActivityCopy.colReads, r.readBytesPerSec)
            IONumber(DiskActivityCopy.colProcesses, Formatting.count(r.processCount), width: countWidth)
            IOText(r.agents.map(DiskActivityCopy.kindName).joined(separator: ", ")).foregroundStyle(.adkText2)
        }
    }
}

struct AgentIOList: View {
    let rows: [AgentIO]

    var body: some View {
        IOList(rows: rows) {
            IOHeader(DiskActivityCopy.colAgent)
            IOHeader(DiskActivityCopy.colWrites, width: rateWidth)
            IOHeader(DiskActivityCopy.colReads, width: rateWidth)
            IOHeader(DiskActivityCopy.colProcesses, width: countWidth)
        } row: { r in
            IOText(DiskActivityCopy.kindName(r.kind))
            IORate(DiskActivityCopy.colWrites, r.writeBytesPerSec)
            IORate(DiskActivityCopy.colReads, r.readBytesPerSec)
            IONumber(DiskActivityCopy.colProcesses, Formatting.count(r.processCount), width: countWidth)
        }
    }
}

struct ProcessIOList: View {
    let rows: [HostProcessIO]
    var control: ProcessControlModel?

    var body: some View {
        IOList(rows: rows) {
            IOHeader(DiskActivityCopy.colProcess)
            IOHeader(DiskActivityCopy.colAgent, width: countWidth)
            IOHeader(DiskActivityCopy.colWorktree)
            IOHeader(DiskActivityCopy.colWrites, width: rateWidth)
            IOHeader(DiskActivityCopy.colReads, width: rateWidth)
            IOHeader(DiskActivityCopy.colWritten, width: rateWidth)
            // The menu column is narrower than its title; the menu itself carries the accessibility label.
            Color.clear.frame(width: actionsWidth, height: 1).accessibilityLabel(ProcessControlCopy.colActions)
        } row: { r in
            HStack(spacing: 6) {
                Text(verbatim: r.name).lineLimit(1).help(r.name)
                if control?.isBackground(r.id) == true {
                    Text(ProcessControlCopy.chipBackground).font(.caption2).lineLimit(1).padding(.horizontal, 5)
                        .background(.adkReviewSoft, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            IOText(r.agent.map(DiskActivityCopy.kindName) ?? "—", width: countWidth).foregroundStyle(.adkText2)
            IOText(r.worktree?.displayName ?? "—").foregroundStyle(.adkText2)
                .help(r.worktree?.root ?? DiskActivityCopy.noAttribution)
            IORate(DiskActivityCopy.colWrites, r.writeBytesPerSec)
            IORate(DiskActivityCopy.colReads, r.readBytesPerSec)
            IONumber(DiskActivityCopy.colWritten, Formatting.bytes(Int64(clamping: r.totalBytesWritten)), width: rateWidth)
            actionsMenu(r).frame(width: actionsWidth)
        }
    }

    @ViewBuilder private func actionsMenu(_ r: HostProcessIO) -> some View {
        if let control {
            let target = ProcessTarget(pid: r.pid, startID: r.startID, name: r.name)
            Menu {
                if control.isBackground(r.id) {
                    Button(ProcessControlCopy.restorePriority) { Task { await control.restorePriority(target) } }
                } else {
                    Button(ProcessControlCopy.background) { Task { await control.request(.background, [target]) } }
                }
                Button(ProcessControlCopy.pause) { Task { await control.request(.pause, [target]) } }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .help(ProcessControlCopy.actionsHelp).accessibilityLabel(ProcessControlCopy.actionsHelp)
        } else {
            Color.clear.frame(height: 1)
        }
    }
}

/// A header row and one row per element, each as tall as its content.
private struct IOList<Item: Identifiable, Header: View, Row: View>: View {
    let rows: [Item]
    @ViewBuilder let header: Header
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        SectionCard(padding: ADKTheme.Spacing.sm) {
            VStack(spacing: 0) {
                line { header }.font(.caption).foregroundStyle(.adkText2)
                ForEach(rows) { item in
                    Divider()
                    line { row(item) }.accessibilityElement(children: .contain)
                }
                if rows.isEmpty {
                    Divider()
                    line { Text(verbatim: "—").foregroundStyle(.adkText3).frame(maxWidth: .infinity) }
                }
            }
        }
    }

    private func line<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        // A fixed trailing gutter keeps the actions menu clear of the scroll bar, which comes and goes with the content.
        HStack(spacing: ADKTheme.Spacing.sm) { content() }.padding(.vertical, 4).padding(.trailing, scrollGutter)
    }
}

/// A column title or text cell: flexible without a `width`.
private struct IOHeader: View {
    let title: String
    var width: CGFloat?
    init(_ title: String, width: CGFloat? = nil) { self.title = title; self.width = width }

    var body: some View {
        Text(title).lineLimit(2).multilineTextAlignment(width == nil ? .leading : .trailing)
            .minimumScaleFactor(0.8).help(title)
            .frame(minWidth: width, maxWidth: width ?? .infinity, alignment: width == nil ? .leading : .trailing)
    }
}

private struct IOText: View {
    let text: String
    var width: CGFloat?
    init(_ text: String, width: CGFloat? = nil) { self.text = text; self.width = width }

    var body: some View {
        Text(verbatim: text).lineLimit(1)
            .frame(minWidth: width, maxWidth: width ?? .infinity, alignment: .leading)
    }
}

private struct IONumber: View {
    let column: String
    let value: String
    let width: CGFloat
    init(_ column: String, _ value: String, width: CGFloat) { self.column = column; self.value = value; self.width = width }

    var body: some View {
        Text(verbatim: value).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: width, alignment: .trailing)
            .accessibilityLabel(Text(verbatim: "\(column): \(value)"))
    }
}

private struct IORate: View {
    let column: String
    let bytesPerSec: Double
    init(_ column: String, _ bytesPerSec: Double) { self.column = column; self.bytesPerSec = bytesPerSec }

    var body: some View {
        IONumber(column, bytesPerSec < 1 ? "—" : MonitorFormatting.rate(bytesPerSec, units: .bytes), width: rateWidth)
    }
}
