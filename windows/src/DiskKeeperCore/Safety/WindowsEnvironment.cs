namespace DiskKeeperCore.Safety;

/// <summary>
/// The Windows base directories a rule template or the protected-path table expands against. Injected, so
/// the guard never reads the real environment and tests pin exact values.
/// </summary>
public sealed class WindowsEnvironment
{
    public string UserProfile { get; }
    public string Temp { get; }
    public string AppData { get; }
    public string LocalAppData { get; }
    public string ProgramData { get; }
    public IReadOnlyDictionary<string, string> Variables { get; }

    public WindowsEnvironment(
        string userProfile,
        string temp,
        string appData,
        string localAppData,
        string programData,
        IReadOnlyDictionary<string, string>? variables = null)
    {
        UserProfile = userProfile;
        Temp = temp;
        AppData = appData;
        LocalAppData = localAppData;
        ProgramData = programData;
        Variables = variables ?? new Dictionary<string, string>();
    }

    /// <summary>Derives the Roaming/Local/ProgramData defaults from a user profile and a temp dir.</summary>
    public static WindowsEnvironment FromProfile(
        string userProfile,
        string temp,
        IReadOnlyDictionary<string, string>? variables = null)
    {
        var drive = userProfile.Length >= 2 && userProfile[1] == ':'
            ? userProfile.Substring(0, 2)
            : "C:";
        return new WindowsEnvironment(
            userProfile,
            temp,
            userProfile + @"\AppData\Roaming",
            userProfile + @"\AppData\Local",
            drive + @"\ProgramData",
            variables);
    }
}
