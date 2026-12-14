import DiskKeeperCore

/// Which item the shared inspector shows, and the list it was picked in. The inspector shows the item only in that
/// list. Arriving in another list drops the pick, so nothing is highlighted there and the first click is a real
/// selection change (`Table` does not write its binding when the clicked row is already selected).
struct InspectorPick: Equatable {
    private(set) var id: ScanItem.ID?
    private(set) var list: SidebarSelection?

    /// The item to show while `selection` is on screen.
    func shown(in selection: SidebarSelection) -> ScanItem.ID? { list == selection ? id : nil }

    /// Every pick records where it was made.
    mutating func pick(_ id: ScanItem.ID?, in selection: SidebarSelection) {
        self.id = id
        list = selection
    }

    mutating func navigated(to selection: SidebarSelection) { if list != selection { id = nil } }
    mutating func clear() { id = nil }
}
