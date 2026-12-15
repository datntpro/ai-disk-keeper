import DiskKeeperCore
import SwiftUI

/// The Trash size, or why it can't be measured. "Open Trash" shows Finder's Trash; this screen never empties it.
struct StorageTrashCard: View {
    let trash: TrashInfo
    /// `.Trashes/<uid>` on other mounted volumes that have one.
    var externalTrashes: [TrashInfo] = []
    let openTrash: () -> Void
    let grantAccess: () -> Void

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) {
                Text(loc("storage.trash.title", "Trash")).font(.headline)
                if let message = trash.state.uiMessage {
                    Text(message).foregroundStyle(.adkText2)
                } else if let bytes = trash.allocatedBytes {
                    Text(loc("storage.trash.size", "\(Formatting.bytes(bytes)) · \(Formatting.count(trash.itemCount ?? 0)) items"))
                        .monospacedDigit()
                }
                ForEach(externalTrashes, id: \.path) { volumeRow($0) }
                if !externalTrashes.isEmpty {
                    Text(loc("storage.trash.emptyInFinder", "To empty a Trash, use Finder (Finder ▸ Empty Trash). This app never deletes Trash contents."))
                        .font(.caption).foregroundStyle(.adkText2)
                }
                HStack {
                    Button(loc("storage.trash.open", "Open Trash"), action: openTrash)
                    if needsAccess {
                        Button(loc("storage.trash.grantFDA", "Grant Full Disk Access…"), action: grantAccess)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var needsAccess: Bool {
        ([trash] + externalTrashes).contains { if case .needsFullDiskAccess = $0.state { true } else { false } }
    }

    @ViewBuilder private func volumeRow(_ t: TrashInfo) -> some View {
        let name = t.volumeName ?? t.path
        if let message = t.state.uiMessage {
            Text(loc("storage.trash.volumeUnavailable", "\(name): \(message)")).foregroundStyle(.adkText2)
        } else if let bytes = t.allocatedBytes {
            Text(loc("storage.trash.volumeRow", "\(name): \(Formatting.bytes(bytes)) · \(Formatting.count(t.itemCount ?? 0)) items"))
                .monospacedDigit()
        }
    }
}
