using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperCore.Cleanup;

namespace DiskKeeperApp.ViewModels.Cleanup;

/// <summary>
/// Turns a <see cref="CleanupBlocker"/> into a localized, user-facing sentence. The engine's own
/// <see cref="CleanupBlocker.Message"/> is English only; this maps the stable <see cref="BlockerCode"/> to a
/// vi/en string and folds in the blocker's <see cref="CleanupBlocker.Detail"/> where it helps (the holding
/// process, the failure text, the protected file names). Unknown codes fall back to the engine message.
/// </summary>
public static class BlockerPresentation
{
    public static string Localize(CleanupBlocker blocker, Strings s)
    {
        string key = "blocker." + blocker.CodeString;
        switch (blocker.Code)
        {
            case BlockerCode.InUse:
                return s.Format(key, blocker.Detail ?? "?");
            case BlockerCode.TrashFailed:
                return s.Format(key, blocker.Detail ?? "");
            case BlockerCode.MethodNotSupported:
                return s.Format(key, blocker.Detail ?? "");
            case BlockerCode.ContainsProtectedContent:
                return s.Format(key, (blocker.Detail ?? "").Replace("|", ", "));
            default:
                // A key present in the table wins; otherwise keep the engine's English message as a fallback.
                string localized = s[key];
                return localized == key ? blocker.Message : localized;
        }
    }
}
