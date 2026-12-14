using System.Text.Json;

namespace DiskKeeperApp.ViewModels.Settings;

/// <summary>The small set of per-user preferences the app remembers between runs.</summary>
public sealed class AppSettings
{
    /// <summary>True once the user has dismissed the first-run panel.</summary>
    public bool FirstRunCompleted { get; set; }
}

/// <summary>
/// Reads and writes <see cref="AppSettings"/> as JSON, by default in <c>%LOCALAPPDATA%\AIDiskKeeper\settings.json</c>
/// (a plain file, not <c>ApplicationData</c>, which throws when the app runs unpackaged). Never throws: a
/// missing, empty or corrupt file reads as the defaults (so the first-run panel shows), and a failed write
/// is reported by the return value and otherwise ignored.
/// </summary>
public sealed class AppSettingsStore
{
    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true };
    /// <summary>A settings file larger than this is ignored (read as defaults).</summary>
    public const int MaxBytes = 64 * 1024;

    private readonly string _path;

    public AppSettingsStore(string path)
        => _path = string.IsNullOrWhiteSpace(path) ? throw new ArgumentException("A settings path is required.", nameof(path)) : path;

    public string Path => _path;

    public static string DefaultPath()
    {
        var root = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (string.IsNullOrWhiteSpace(root))
            root = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return System.IO.Path.Combine(root, "AIDiskKeeper", "settings.json");
    }

    public AppSettings Load()
    {
        try
        {
            var info = new FileInfo(_path);
            if (!info.Exists || info.Length > MaxBytes) return new AppSettings();
            using var stream = new FileStream(_path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            var loaded = JsonSerializer.Deserialize<AppSettings>(stream);
            return loaded ?? new AppSettings();
        }
        catch (Exception)
        {
            return new AppSettings();
        }
    }

    /// <summary>Writes atomically (temp file then move). Returns false if it could not be saved.</summary>
    public bool Save(AppSettings settings)
    {
        try
        {
            var dir = System.IO.Path.GetDirectoryName(_path);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            var tmp = _path + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(settings, Options));
            File.Move(tmp, _path, overwrite: true);
            return true;
        }
        catch (Exception)
        {
            return false;
        }
    }
}
