import DiskKeeperCore
import Foundation
import MetricKit

/// Where diagnostics come from. The center registers a source only while crash reports are on.
@MainActor
protocol DiagnosticSource: AnyObject {
    func start(handler: @escaping @MainActor ([RawDiagnosticPayload]) -> Void)
    func stop()
}

/// MetricKit behind `DiagnosticSource`. It listens for diagnostic payloads only (`didReceive(_: [MXDiagnosticPayload])`),
/// keeps crash and hang diagnostics, and never asks MetricKit for older (already delivered) payloads.
@MainActor
final class MetricKitDiagnosticSource: NSObject, DiagnosticSource, MXMetricManagerSubscriber {
    private var handler: (@MainActor ([RawDiagnosticPayload]) -> Void)?

    func start(handler: @escaping @MainActor ([RawDiagnosticPayload]) -> Void) {
        self.handler = handler
        MXMetricManager.shared.add(self)
    }

    func stop() {
        MXMetricManager.shared.remove(self)
        handler = nil
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let raw = payloads.map { p -> RawDiagnosticPayload in
            var items: [RawDiagnostic] = []
            for d in p.crashDiagnostics ?? [] { items.append(RawDiagnostic(category: .crash, json: d.jsonRepresentation())) }
            for d in p.hangDiagnostics ?? [] { items.append(RawDiagnostic(category: .hang, json: d.jsonRepresentation())) }
            return RawDiagnosticPayload(begin: p.timeStampBegin, diagnostics: items)
        }
        Task { @MainActor [weak self] in self?.handler?(raw) }
    }
}
