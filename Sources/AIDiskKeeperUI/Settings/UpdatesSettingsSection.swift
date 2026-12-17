import SwiftUI

/// Settings → General → Updates: the consent toggle for the daily check, plus a manual check.
struct UpdatesSettingsSection: View {
    let model: UpdateSettingsModel

    var body: some View {
        Section(UpdateCopy.section) {
            Toggle(UpdateCopy.automatic, isOn: Binding(
                get: { model.automaticChecks }, set: { model.setAutomaticChecks($0) }))
                .disabled(!model.isAvailable)
            Button(UpdateCopy.checkNow) { model.checkNow() }
            Text(model.isAvailable ? UpdateCopy.note : UpdateCopy.unavailable)
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { model.refresh() }
    }
}
