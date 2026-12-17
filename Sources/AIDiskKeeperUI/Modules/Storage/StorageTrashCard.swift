import DiskKeeperCore
import SwiftUI

/// The Trash size, or why it can't be measured. "Open Trash" shows Finder's Trash; this screen never empties it.
struct StorageTrashCard: View {
    let trash: TrashInfo
    /// The startup volume's name: labels the home Trash row once volume rows appear beside it.
    var homeName: String?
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
                    Text(Self.homeRowText(bytes: bytes, items: trash.itemCount ?? 0, homeName: homeName, hasVolumeRows: !externalTrashes.isEmpty))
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

    /// Without volume rows the line stays as it was; beside them it is prefixed so the rows read as a list.
    static func homeRowText(bytes: Int64, items: Int, homeName: String?, hasVolumeRows: Bool) -> String {
        guard hasVolumeRows else {
            return loc("storage.trash.size", "\(Formatting.bytes(bytes)) · \(Formatting.count(items)) items")
        }
        let name = homeName ?? loc("storage.trash.homeName", "Your Trash")
        return loc("storage.trash.volumeRow", "\(name): \(Formatting.bytes(bytes)) · \(Formatting.count(items)) items")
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
