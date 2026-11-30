using System.Text.Json;
using System.Text.Json.Serialization;

namespace DiskKeeperCore;

/// <summary>
/// Shared JSON options: camelCase property names and camelCase enum values, so the Windows domain model
/// round-trips with the same field spelling the macOS build uses (e.g. <c>safe</c>, <c>aiToolData</c>).
/// </summary>
public static class DiskKeeperJson
{
    public static readonly JsonSerializerOptions Options = CreateOptions();

    private static JsonSerializerOptions CreateOptions()
    {
        var o = new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            WriteIndented = false,
        };
        o.Converters.Add(new JsonStringEnumConverter(JsonNamingPolicy.CamelCase, allowIntegerValues: false));
        return o;
    }
}
