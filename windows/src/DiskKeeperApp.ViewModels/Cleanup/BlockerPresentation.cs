using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperCore.Cleanup;

namespace DiskKeeperApp.ViewModels.Cleanup;

/// <summary>
/// Turns a <see cref="CleanupBlocker"/> (or a stored audit reason token) into a localized, user-facing
/// sentence. The engine's own <see cref="CleanupBlocker.Message"/> is English only; this maps the stable
/// <see cref="BlockerCode"/> to a vi/en string and folds in the detail where it helps (the holding process,
/// the failure text, the protected file names). The switch has no <c>default</c> on purpose: adding a
/// <see cref="BlockerCode"/> fails the exhaustiveness test in BlockerLocalizationTests until it gets a case and a string.
/// </summary>
public static class BlockerPresentation
{
    public static string Localize(CleanupBlocker blocker, Strings s) => Localize(blocker.Code, blocker.Detail, s);

    /// <summary>Localizes one <c>reasons</c> token from <c>audit.jsonl</c> (<c>code</c> or <c>code:detail</c>).</summary>
    public static string FromAuditCode(string auditReason, Strings s)
    {
        if (CleanupBlocker.TryParseCode(auditReason, out var code, out var detail))
            return Localize(code, detail, s);
        // A token written by a newer build: still a sentence in the UI language, never the raw code.
        return s["blocker.unknown"];
    }

    private static string Localize(BlockerCode code, string? detail, Strings s)
    {
        string key = "blocker." + CleanupBlocker.CodeStringFor(code);
        switch (code)
        {
            case BlockerCode.InUse:
                return s.Format(key, detail ?? "?");
            case BlockerCode.TrashFailed:
            case BlockerCode.MethodNotSupported:
                return s.Format(key, detail ?? "");
            case BlockerCode.ContainsProtectedContent:
                return s.Format(key, (detail ?? "").Replace("|", ", "));
            case BlockerCode.ProtectedContentScanIncomplete:
                return s.Format(key, detail ?? "?");
            case BlockerCode.SymlinkInParentChain when detail is not null:
                // CleanupBlocker.ParentChanged reuses this code with the reason as detail: the parent did not
                // necessarily become a link, so do not claim it did.
                return s["blocker.parentChanged"];
            case BlockerCode.KeepTier:
            case BlockerCode.NotActionable:
            case BlockerCode.ToolCommandUnavailable:
            case BlockerCode.NotBulkSelectable:
            case BlockerCode.ProtectedPath:
            case BlockerCode.Missing:
            case BlockerCode.IsReparsePoint:
            case BlockerCode.SymlinkInParentChain:
            case BlockerCode.IdentityChanged:
            case BlockerCode.ChangedSinceScan:
            case BlockerCode.InUseUnknown:
            case BlockerCode.Duplicate:
            case BlockerCode.NestedInAnotherItem:
            case BlockerCode.SizingFailed:
            case BlockerCode.TrashUnsupported:
                return s[key];
        }
        // Unreachable for a defined code; an undefined enum value still gets a localized sentence.
        return s["blocker.unknown"];
    }
}
