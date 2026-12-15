import Darwin
import Foundation

/// What Finder wrote into one iPhone/iPad backup folder (`Info.plist`, `Manifest.plist`). Display only.
public struct DeviceBackupInfo: Sendable, Hashable {
    public let deviceName: String
    public let productName: String?
    public let productVersion: String?
    public let lastBackupDate: Date?
    /// nil when `Manifest.plist` is missing or unreadable.
    public let isEncrypted: Bool?
}

/// Reads the two small property lists of a backup folder to label its row. Never follows symlinks, never reads
/// more than `maxBytes` per file, and returns nil (the caller keeps the folder name) on anything unexpected.
public enum DeviceBackupReader {
    static let maxBytes = 4 * 1024 * 1024

    public static func read(folder: String) -> DeviceBackupInfo? {
        guard let info = plist(folder + "/Info.plist"), let name = clean(info["Device Name"] as? String) else { return nil }
        let manifest = plist(folder + "/Manifest.plist")
        return DeviceBackupInfo(deviceName: name, productName: clean(info["Product Name"] as? String)
                                    ?? clean(info["Display Name"] as? String),
                                productVersion: clean(info["Product Version"] as? String),
                                lastBackupDate: info["Last Backup Date"] as? Date,
                                isEncrypted: manifest?["IsEncrypted"] as? Bool)
    }

    private static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = String(s.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint
            && $0.properties.generalCategory != .control && $0.properties.generalCategory != .format }.prefix(80))
            .trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    private static func plist(_ path: String) -> [String: Any]? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0, st.st_size <= maxBytes else { return nil }
        let data = FileHandle(fileDescriptor: fd, closeOnDealloc: false).readData(ofLength: maxBytes)
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }
}
