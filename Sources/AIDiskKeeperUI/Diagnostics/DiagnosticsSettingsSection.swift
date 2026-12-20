import SwiftUI

/// Settings › General › Crash reports: the consent toggle, the review sheet and the note.
struct DiagnosticsSettingsSection: View {
    let center: DiagnosticsCenter
    @State private var showReview = false

    var body: some View {
        Section(DiagnosticsCopy.section) {
            Toggle(DiagnosticsCopy.toggle, isOn: Binding(get: { center.isEnabled }, set: toggled))
            Button(DiagnosticsCopy.review(center.count)) { center.refresh(); showReview = true }
                .disabled(!center.canReview)
            Text(DiagnosticsCopy.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { center.refresh() }
        .sheet(isPresented: $showReview) { DiagnosticReportsView(center: center) }
        .alert(DiagnosticsCopy.offTitle, isPresented: Binding(get: { center.askingTurnOff }, set: { center.askingTurnOff = $0 })) {
            Button(DiagnosticsCopy.offDelete, role: .destructive) { center.answerTurnOff(.deleteSaved) }
            Button(DiagnosticsCopy.offKeep) { center.answerTurnOff(.keep) }
            Button(DiagnosticsCopy.cancel, role: .cancel) { center.answerTurnOff(.cancel) }
        } message: {
            Text(DiagnosticsCopy.offText(center.count))
        }
    }

    private func toggled(_ on: Bool) {
        if on { center.setEnabled(true) } else { center.requestTurnOff() }   // stays on until the user answers
    }
}
