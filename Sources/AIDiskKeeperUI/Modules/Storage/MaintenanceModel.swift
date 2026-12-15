import AppKit
import DiskKeeperCore
import Foundation
import Observation

/// The Maintenance card's state. Nothing runs without `confirm()`, which the confirm sheet's button calls; the model
/// only ever passes a `MaintenanceAction` (a closed two-case enum) on, never text.
@MainActor @Observable
final class MaintenanceModel {
    enum Phase: Equatable {
        case idle
        /// The confirm sheet is up for this action.
        case confirming(MaintenanceAction)
        case running(MaintenanceAction)
        case finished(MaintenanceAction, MaintenanceOutcome)
        /// The audit log could not be written, so nothing was run.
        case auditUnavailable(MaintenanceAction)
    }

    private(set) var phase: Phase = .idle
    /// The action whose command was just copied (for the "Copied" label).
    private(set) var copied: MaintenanceAction?

    @ObservationIgnored private let run: (@Sendable (MaintenanceAction) async throws -> MaintenanceOutcome)?
    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private var task: Task<Void, Never>?

    /// `run == nil` (previews, tests of other screens) makes the model unable to run anything.
    init(run: (@Sendable (MaintenanceAction) async throws -> MaintenanceOutcome)? = nil, pasteboard: NSPasteboard = .general) {
        self.run = run; self.pasteboard = pasteboard
    }

    static func live(environment: PathEnvironment) -> MaintenanceModel {
        let runner = MaintenanceRunner(audit: AuditLog(fileURL: AuditLog.defaultURL(environment: environment)))
        return MaintenanceModel(run: { try await runner.run($0) })
    }

    var canRun: Bool { run != nil }
    var isRunning: Bool { if case .running = phase { true } else { false } }

    func requestRun(_ action: MaintenanceAction) {
        guard canRun, !isRunning else { return }
        phase = .confirming(action)
    }

    func cancelConfirm() {
        if case .confirming = phase { phase = .idle }
    }

    func dismissResult() {
        if case .running = phase { return }
        phase = .idle
    }

    /// Runs the action the confirm sheet is showing. Any other phase does nothing.
    func confirm() {
        guard case .confirming(let action) = phase, let run, task == nil else { return }
        phase = .running(action)
        task = Task { [weak self] in
            let next: Phase
            do { next = .finished(action, try await run(action)) }
            catch is AuditLogError { next = .auditUnavailable(action) }
            catch { next = .finished(action, .failed(exitStatus: -1, message: "")) }
            self?.phase = next
            self?.task = nil
        }
    }

    /// Puts exactly `action.copyCommand` on the pasteboard. Never runs it.
    func copyCommand(_ action: MaintenanceAction) {
        pasteboard.clearContents()
        pasteboard.setString(action.copyCommand, forType: .string)
        copied = action
    }

    func settle() async {
        while let current = task { await current.value }
    }
}
