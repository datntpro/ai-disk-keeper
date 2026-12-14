using System.Globalization;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperCore.Cleanup;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Cleanup;

/// <summary>One row in the dry-run preview: an item that will move to the Recycle Bin, or one that is blocked.</summary>
public sealed class CleanupPlanRow
{
    public CleanupPlanRow(CleanupPlanEntry entry, Strings s)
    {
        var item = entry.Item;
        Name = string.IsNullOrEmpty(item.DisplayName) ? item.Path : item.DisplayName;
        Path = item.Path;
        SizeHuman = Bytes.Human(item.SizeAllocated);
        TierLabel = TierPresentation.Label(item.Tier, s);
        TierColorHex = TierPresentation.ColorHex(item.Tier);
        TierGlyph = TierPresentation.Glyph(item.Tier);
        IsExecutable = entry.IsExecutable;
        // A blocked row lists its reasons; an executable one has none.
        BlockerText = entry.Blockers.Count == 0
            ? string.Empty
            : string.Join(" · ", entry.Blockers.Select(b => BlockerPresentation.Localize(b, s)));
        HasBlocker = BlockerText.Length > 0;
    }

    public string Name { get; }
    public string Path { get; }
    public string SizeHuman { get; }
    public string TierLabel { get; }
    public string TierColorHex { get; }
    public string TierGlyph { get; }
    public bool IsExecutable { get; }
    public string BlockerText { get; }
    public bool HasBlocker { get; }
}

/// <summary>One row on the results screen: what actually happened to one item.</summary>
public sealed class CleanupResultRow
{
    public CleanupResultRow(CleanupItemResult result, ScanItem? item, Strings s)
    {
        Name = item is not null && !string.IsNullOrEmpty(item.DisplayName)
            ? item.DisplayName
            : System.IO.Path.GetFileName(result.Path.TrimEnd('\\')) is { Length: > 0 } fn ? fn : result.Path;
        Path = result.Path;
        SizeHuman = Bytes.Human(result.Bytes);
        Kind = result.Outcome.Kind;

        switch (result.Outcome)
        {
            case CleanupOutcome.Trashed:
                OutcomeText = s["result.trashed"];
                DetailText = string.Empty;
                break;
            case CleanupOutcome.Skipped skipped:
                OutcomeText = s["result.skipped"];
                DetailText = string.Join(" · ", skipped.Blockers.Select(b => BlockerPresentation.Localize(b, s)));
                break;
            case CleanupOutcome.Failed failed:
                OutcomeText = s["result.failed"];
                DetailText = failed.Error;
                break;
            default:
                OutcomeText = s["result.notAttempted"];
                DetailText = string.Empty;
                break;
        }
        HasDetail = DetailText.Length > 0;
    }

    public string Name { get; }
    public string Path { get; }
    public string SizeHuman { get; }
    public string Kind { get; }
    public string OutcomeText { get; }
    public string DetailText { get; }
    public bool HasDetail { get; }
}

/// <summary>One row in the history screen, read from a line of <c>audit.jsonl</c>.</summary>
public sealed class CleanupHistoryRow
{
    public CleanupHistoryRow(AuditRecord record, Strings s)
    {
        TimestampText = record.Timestamp.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);
        Path = record.Path;
        SizeHuman = Bytes.Human(record.Bytes);
        ToolDisplay = record.Tool.KnownDisplayName ?? record.Tool.RawValue;
        ResultText = record.Result switch
        {
            "trashed" => s["result.trashed"],
            "skipped" => s["result.skipped"],
            "failed" => s["result.failed"],
            _ => record.Result,
        };
        var detail = new List<string>();
        if (!string.IsNullOrEmpty(record.RecycledPath)) detail.Add(record.RecycledPath!);
        if (record.Reasons.Count > 0) detail.Add(string.Join(" · ", record.Reasons.Select(r => BlockerPresentation.FromAuditCode(r, s))));
        if (!string.IsNullOrEmpty(record.Error)) detail.Add(record.Error!);
        DetailText = string.Join(" · ", detail);
        HasDetail = DetailText.Length > 0;
    }

    public string TimestampText { get; }
    public string Path { get; }
    public string SizeHuman { get; }
    public string ToolDisplay { get; }
    public string ResultText { get; }
    public string DetailText { get; }
    public bool HasDetail { get; }
}
