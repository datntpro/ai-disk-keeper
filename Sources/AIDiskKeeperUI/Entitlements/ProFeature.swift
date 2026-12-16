/// Commercialization plan §3, Pro column. Safety features (audit log, protected paths, Keep, dry-run preview)
/// are never here: they are free forever and no entitlement check may appear in deletion-safety code.
public enum ProFeature: String, CaseIterable, Sendable {
    case scheduledScans        // Care Scan: scheduled scans
    case diskMapTrash          // Disk Map: send to review/Trash from the map
    case reviewTierCleanup     // AI tools: clean Review-tier items (models, worktrees)
    case worktreeRemoval       // Worktrees: Remove N worktrees…
    case toolCommands          // brew cleanup, simctl (T39b)
    case dockerCleanup         // Docker (T17)
    case largeOldBulkCleanup   // Large & Old: bulk cleanup
    case duplicatesCleanup     // Duplicates: auto keep-one + clean
    case uninstallerActions    // uninstall app + leftovers, orphans, Quit/Force Quit
    case startupItemActions    // Startup Items: review → Trash
    case menuBarInsights       // menu bar: Safe total + AI data growth
    case lowSpaceAlert         // low disk space alert
    case systemMonitor         // menu bar system monitor (T50)
    case maintenanceActions    // Storage ▸ Maintenance: flush DNS cache, reindex Spotlight (T68)
}
