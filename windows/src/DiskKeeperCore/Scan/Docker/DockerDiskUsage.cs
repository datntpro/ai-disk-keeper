using System.Text.Json;

namespace DiskKeeperCore.Scan;

/// <summary>One Docker object (image, volume or build-cache record) read from <c>docker system df -v</c>.</summary>
internal sealed record DockerObject(IReadOnlyDictionary<string, string> Fields)
{
    public string Get(string key) => Fields.TryGetValue(key, out var v) ? v : string.Empty;
}

/// <summary>
/// The parsed result of <c>docker system df -v --format "{{json .}}"</c>: the Images, Volumes and BuildCache
/// arrays. Every field is a string (Docker prints them that way); numbers are parsed by
/// <see cref="DockerSize"/>. Read-only: parsing never touches Docker. Port of the macOS <c>DockerJSON</c>.
/// </summary>
internal sealed class DockerDiskUsage
{
    public IReadOnlyList<DockerObject> Images { get; }
    public IReadOnlyList<DockerObject> Volumes { get; }
    public IReadOnlyList<DockerObject> BuildCache { get; }

    private DockerDiskUsage(
        IReadOnlyList<DockerObject> images,
        IReadOnlyList<DockerObject> volumes,
        IReadOnlyList<DockerObject> buildCache)
    {
        Images = images;
        Volumes = volumes;
        BuildCache = buildCache;
    }

    /// <summary>Parses the single JSON object. Returns null on malformed or non-object input.</summary>
    public static DockerDiskUsage? Parse(string json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Object) return null;
            return new DockerDiskUsage(
                ReadArray(doc.RootElement, "Images"),
                ReadArray(doc.RootElement, "Volumes"),
                ReadArray(doc.RootElement, "BuildCache"));
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static IReadOnlyList<DockerObject> ReadArray(JsonElement root, string name)
    {
        if (!root.TryGetProperty(name, out var array) || array.ValueKind != JsonValueKind.Array)
            return Array.Empty<DockerObject>();

        var result = new List<DockerObject>();
        foreach (var element in array.EnumerateArray())
        {
            if (element.ValueKind != JsonValueKind.Object) continue;
            var fields = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var prop in element.EnumerateObject())
                fields[prop.Name] = prop.Value.ValueKind == JsonValueKind.String
                    ? prop.Value.GetString() ?? string.Empty
                    : prop.Value.ToString();
            result.Add(new DockerObject(fields));
        }
        return result;
    }
}
