import DiskKeeperCore
import Foundation
import os

/// Wording for the unavailable-simulator items (a code scanner, so not in the rule JSON).
enum DevToolsTexts: Sendable {
    nonisolated static func text(for item: ScanItem) -> ScannerTexts.Text? {
        switch item.ruleID {
        case "tool.devtools.simulator.unavailable":
            return ScannerTexts.Text(name: nil, explanation: explanation(runtime: runtime(of: item)))
        case SimctlToolCommands.runtimeRuleID:
            return runtimeText(for: item)
        case "system.ios-backups":
            return backupText(for: item)
        default:
            return nil
        }
    }

    /// `iOS 17.5 (21F79) simulator runtime · simulators: 5` -> the name and a plain explanation. A running simulator
    /// means Keep; shut-down simulators that use the runtime are counted and become unavailable once it is removed.
    nonisolated private static func runtimeText(for item: ScanItem) -> ScannerTexts.Text {
        var label = item.displayName
        var simulators = 0
        if let r = label.range(of: SimulatorRuntimeScanner.countSuffix) {
            simulators = Int(label[r.upperBound...]) ?? 0
            label = String(label[..<r.lowerBound])
        }
        label = label.replacingOccurrences(of: " simulator runtime", with: "")
        let name = loc("devtools.runtime.name", "\(label) simulator runtime")
        let explanation: String
        if item.tier == .keep {
            explanation = loc("devtools.runtime.inUse", "A simulator that uses \(label) is running, so this runtime is kept.")
        } else if simulators > 0 {
            explanation = loc("devtools.runtime.explain.simulators",
                              "The simulator runtime for \(label). Removing it frees the download. Simulators using it: \(simulators). They become unavailable after the runtime is removed and can't start until you download it again in Xcode.")
        } else {
            explanation = loc("devtools.runtime.explain",
                              "The simulator runtime for \(label). Removing it frees the download. Simulators that use it can't start until you download it again in Xcode.")
        }
        return ScannerTexts.Text(name: name, explanation: explanation)
    }

    /// Finder backups: the device name, model and date from the backup's own Info.plist; the folder name when unreadable.
    nonisolated private static func backupText(for item: ScanItem) -> ScannerTexts.Text? {
        guard let info = BackupLabels.info(for: item.path) else { return nil }
        let name = info.productName.map { "\(info.deviceName) (\($0))" } ?? info.deviceName
        let date = info.lastBackupDate.map { $0.formatted(date: .abbreviated, time: .omitted) }
            ?? loc("devtools.backup.unknownDate", "an unknown date")
        let base = loc("devtools.backup.explain",
                       "A Finder backup of \(info.deviceName), last made \(date). Deleting it means you can't restore the device to this backup. If it's your only backup, keep it. Never marked Safe.")
        let explanation = info.isEncrypted == true
            ? base + " " + loc("devtools.backup.encrypted", "This backup is encrypted, so it also holds saved passwords. You need its password to restore it.")
            : base
        return ScannerTexts.Text(name: name, explanation: explanation)
    }

    /// The runtime in `Name (iOS 17.5)`; empty when the name has no suffix.
    nonisolated static func runtime(of item: ScanItem) -> String {
        guard item.displayName.hasSuffix(")"), let open = item.displayName.lastIndex(of: "(") else { return "" }
        return String(item.displayName[item.displayName.index(after: open)..<item.displayName.index(before: item.displayName.endIndex)])
    }

    nonisolated static func explanation(runtime: String) -> String {
        loc("devtools.simulator.explain",
            "A simulator for \(runtime), which is no longer installed, so it can't start. Deleting it with simctl removes the device and the apps and data inside it.")
    }
}

/// One read of a backup's plists per folder; rows ask for their label many times.
enum BackupLabels: Sendable {
    private static let cache = OSAllocatedUnfairLock(initialState: [String: DeviceBackupInfo?]())

    nonisolated static func info(for path: String) -> DeviceBackupInfo? {
        if let hit = cache.withLock({ $0[path] }) { return hit }
        let info = DeviceBackupReader.read(folder: path)
        cache.withLock { $0[path] = .some(info) }
        return info
    }
}
