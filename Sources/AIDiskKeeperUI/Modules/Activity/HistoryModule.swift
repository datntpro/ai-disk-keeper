import DiskKeeperCore
import SwiftUI

/// Cleanup History: a read-only view of the audit log, with a CSV export.
enum HistoryModule: ModuleProvider {
    static let descriptor = ModuleDescriptor(id: .history, section: .activity, order: 1, symbol: "clock.arrow.circlepath",
                                             isEnabled: true)

    @MainActor static func model(_ ctx: ModuleContext) -> HistoryModel {
        let env = ctx.env.pathEnvironment
        return ctx.suite.state(.history) {
            let logURL = AuditLog.defaultURL(environment: env)
            let guardObj = try? ProtectedPaths(homeDirectory: env.home, temporaryDirectory: env.temporaryDirectory)
            let archiver = LogArchiver(environment: env, pathGuard: guardObj, auditLog: AuditLog(fileURL: logURL))
            return HistoryModel(
                logURL: logURL,
                home: env.home,
                archiveRoot: LogArchiver.archiveRootURL(environment: env).path,
                restoreHandler: { record in
                    guard let archivePath = record.archivePath else { throw RestoreError.archiveNotFound("") }
                    return try await archiver.restore(archivePath: archivePath, originalPath: record.path, conflictPolicy: .refuse)
                }
            )
        }
    }

    @MainActor static func makeDetail(_ ctx: ModuleContext) -> AnyView {
        AnyView(HistoryView(model: model(ctx), coordinator: ctx.suite.cleanup))
    }
}
