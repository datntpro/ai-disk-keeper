import AppKit
import DiskKeeperCore
import SwiftUI

/// The review sheet: the list on the left, the selected report on the right.
struct DiagnosticReportsView: View {
    let center: DiagnosticsCenter
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?
    @State private var confirmDeleteAll = false

    private var selected: StoredDiagnostic? {
        center.reports.first { $0.id == selection } ?? center.reports.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(DiagnosticsCopy.sheetTitle).font(.headline)
            if let preview = center.issuePreview {
                GitHubPreview(summary: preview, cancel: { center.cancelIssuePreview() }, open: { center.confirmIssue() })
            } else {
                HStack(alignment: .top, spacing: 12) {
                    list.frame(width: 190)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                HStack {
                    Button(role: .destructive) { confirmDeleteAll = true } label: {
                        Text(DiagnosticsCopy.deleteAll).foregroundStyle(center.reports.isEmpty ? Color.adkText3 : Color.adkDangerInk)
                    }
                    .disabled(center.reports.isEmpty)
                    Spacer()
                    Button(DiagnosticsCopy.done) { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 640, height: 470)
        .onAppear { center.refresh(); center.clearError(); center.cancelIssuePreview() }
        .onDisappear { center.cancelIssuePreview() }
        .alert(DiagnosticsCopy.deleteAllTitle, isPresented: $confirmDeleteAll) {
            Button(DiagnosticsCopy.deleteAllConfirm, role: .destructive) { center.deleteAll(); selection = nil }
            Button(DiagnosticsCopy.cancel, role: .cancel) {}
        } message: { Text(DiagnosticsCopy.deleteAllText) }
    }

    private var list: some View {
        List(selection: Binding(get: { selected?.id }, set: { selection = $0 })) {
            ForEach(center.reports) { r in
                VStack(alignment: .leading, spacing: 1) {
                    Text(DiagnosticsCopy.kindTitle(r.report)).font(.callout)
                    Text(DiagnosticsCopy.displayDate(r.report.date)).font(.caption).foregroundStyle(.secondary)
                }
                .tag(r.id)
            }
        }
        .overlay { if center.reports.isEmpty { Text(DiagnosticsCopy.empty).foregroundStyle(.secondary) } }
        .overlay(RoundedRectangle(cornerRadius: ADKTheme.Radius.sm).stroke(Color.adkLine))
    }

    @ViewBuilder private var detail: some View {
        if let r = selected {
            VStack(alignment: .leading, spacing: 8) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    row(DiagnosticsCopy.kindLabel, r.report.kind == .crash ? DiagnosticsCopy.crash : DiagnosticsCopy.hang)
                    row(DiagnosticsCopy.dateLabel, DiagnosticsCopy.displayDate(r.report.date))
                    row(DiagnosticsCopy.appLabel, r.report.appVersion)
                    row(DiagnosticsCopy.macOSLabel, DiagnosticsCopy.osLine(r.report))
                    if let reason = r.report.summary.reason { row(DiagnosticsCopy.reasonLabel, reason) }
                    if let frame = DiagnosticsCopy.topFrame(r.report) { row(DiagnosticsCopy.topFrameLabel, frame) }
                }
                Text(DiagnosticsCopy.rawLabel).font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    Text(verbatim: r.rawJSON).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading).padding(8)
                }
                .background(Color.adkSunken, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.sm))
                if r.report.truncated == true {
                    Text(DiagnosticsCopy.truncatedNote).font(.caption).foregroundStyle(.secondary)
                }
                if let error = center.lastError { Text(error).font(.caption).foregroundStyle(Color.adkDangerInk) }
                HStack {
                    Spacer()
                    Button(DiagnosticsCopy.copy) { center.copy(r) }
                    Button(DiagnosticsCopy.save) { save(r) }
                    Button(DiagnosticsCopy.github) { center.previewIssue(for: r) }
                    Button(role: .destructive) { center.delete(r); selection = nil } label: {
                        Text(DiagnosticsCopy.delete).foregroundStyle(Color.adkDangerInk)
                    }
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).font(.callout).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            Text(verbatim: value).font(.callout).textSelection(.enabled)
        }
    }

    private func save(_ r: StoredDiagnostic) {
        center.saveReport(r) {   // a cancelled panel returns nil: nothing is written
            let panel = NSSavePanel()
            panel.nameFieldStringValue = r.fileName
            panel.message = DiagnosticsCopy.saveMessage
            panel.canCreateDirectories = true
            return panel.runModal() == .OK ? panel.url : nil
        }
    }
}

/// The exact public text, with a bold warning, before anything opens in the browser.
struct GitHubPreview: View {
    let summary: PublicSummary
    let cancel: () -> Void
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(DiagnosticsCopy.ghTitle).font(.title3.bold())
            Label(DiagnosticsCopy.ghWarning, systemImage: "exclamationmark.triangle")
                .font(.callout.bold()).foregroundStyle(Color.adkDangerInk)
            Text(DiagnosticsCopy.ghTitleLabel).font(.caption).foregroundStyle(.secondary)
            box(summary.title)
            Text(DiagnosticsCopy.ghBodyLabel).font(.caption).foregroundStyle(.secondary)
            ScrollView { box(summary.sentBody(truncatedMarker: DiagnosticsCopy.publicLabels.truncated)) }
            Text(DiagnosticsCopy.ghNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(DiagnosticsCopy.cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button(DiagnosticsCopy.ghOpen, action: open).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func box(_ text: String) -> some View {
        Text(verbatim: text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            .background(Color.adkSunken, in: RoundedRectangle(cornerRadius: ADKTheme.Radius.sm))
    }
}
