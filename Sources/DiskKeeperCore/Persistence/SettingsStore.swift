import Darwin
import Foundation

/// Reads and writes `AppSettings` as JSON (default: Application Support/AIDiskKeeper/settings.json).
public struct SettingsStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    public static func defaultFileURL(environment: PathEnvironment) -> URL {
        URL(fileURLWithPath: environment.applicationSupport + "/AIDiskKeeper/settings.json")
    }

    public init(environment: PathEnvironment) { self.init(fileURL: Self.defaultFileURL(environment: environment)) }

    /// Missing file → defaults. A corrupt or newer-version file is moved aside to `settings.json.corrupt-<time>`
    /// and defaults are returned with a warning.
    public func load() -> (AppSettings, ScanWarning?) {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            // Only a path that really isn't there is "no settings yet". Anything else (EACCES, a directory, an I/O
            // error) means the user's rules are unknown: fail closed, and leave the existing path untouched.
            if Self.pathIsAbsent(fileURL.path) { return (.defaults, nil) }
            return (.defaults, ScanWarning(kind: .other, path: fileURL.path,
                                           message: "Your settings file exists but couldn't be read. Default settings are in use.",
                                           code: .settingsUnreadable(backupName: nil)))
        }
        do {
            let settings = try JSONDecoder().decode(AppSettings.self, from: data)
            guard settings.schemaVersion <= AppSettings.currentSchemaVersion, settings.schemaVersion >= 1 else {
                throw CocoaError(.coderInvalidValue)
            }
            return (settings, nil)
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent(fileURL.lastPathComponent + ".corrupt-\(stamp)")
            try? FileManager.default.removeItem(at: backup)
            let moved = (try? FileManager.default.moveItem(at: fileURL, to: backup)) != nil
            let note = moved ? "Your previous settings were unreadable and were backed up as \(backup.lastPathComponent)."
                             : "Your previous settings were unreadable."
            return (.defaults, ScanWarning(kind: .other, path: fileURL.path,
                                           message: note + " Default settings are in use.",
                                           code: .settingsUnreadable(backupName: moved ? backup.lastPathComponent : nil)))
        }
    }

    /// True only when lstat says ENOENT/ENOTDIR (the file vanished or never existed).
    static func pathIsAbsent(_ path: String) -> Bool {
        var st = Darwin.stat()
        if lstat(path, &st) == 0 { return false }
        return errno == ENOENT || errno == ENOTDIR
    }

    /// The settings in the file when it is now readable and valid (the user fixed it), else nil. Never moves or writes anything.
    public func readIfRecovered() -> AppSettings? {
        guard let data = try? Data(contentsOf: fileURL),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data),
              s.schemaVersion >= 1, s.schemaVersion <= AppSettings.currentSchemaVersion else { return nil }
        return s
    }

    /// Saving never replaces an existing file that can't be read back as valid settings: that file may hold the user's
    /// only copy of their rules.
    func guardExistingFile() throws {
        if Self.pathIsAbsent(fileURL.path) { return }
        guard let data = try? Data(contentsOf: fileURL),
              let existing = try? JSONDecoder().decode(AppSettings.self, from: data),
              existing.schemaVersion >= 1, existing.schemaVersion <= AppSettings.currentSchemaVersion else {
            throw SettingsStoreError.existingFileUnreadable(fileURL.path)
        }
    }

    public func save(_ settings: AppSettings) throws {
        try guardExistingFile()
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try DiskKeeperJSON.makeEncoder(pretty: true).encode(settings)
        try data.write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

public enum SettingsStoreError: Error, Equatable, Sendable {
    /// settings.json exists but can't be read or decoded; it was left untouched.
    case existingFileUnreadable(String)
}
