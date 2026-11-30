using System.Text.Json;
using DiskKeeperCore;
using DiskKeeperCore.Model;
using DiskKeeperCore.Rules;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;

// adk-scan: a tiny read-only entry point that runs the scan engine over a home tree and prints what it
// found. It never deletes, moves or opens file content. Intended to prove the read-only scan works and to
// eyeball rule coverage on a real or fake %USERPROFILE%.
//
//   adk-scan [--root DIR] [--rules-dir DIR] [--json]
//
// --root points the scan at a (possibly fake) user profile; everything is resolved under it. Default is the
// real %USERPROFILE%.

string? root = null;
string? rulesDir = null;
bool json = false;

for (int i = 0; i < args.Length; i++)
{
    switch (args[i])
    {
        case "--root" when i + 1 < args.Length: root = args[++i]; break;
        case "--rules-dir" when i + 1 < args.Length: rulesDir = args[++i]; break;
        case "--json": json = true; break;
        case "-h" or "--help":
            Console.WriteLine("usage: adk-scan [--root DIR] [--rules-dir DIR] [--json]");
            return 0;
        default:
            Console.Error.WriteLine($"unknown argument: {args[i]}");
            return 2;
    }
}

string userProfile = root ?? Environment.GetEnvironmentVariable("USERPROFILE")
    ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
if (string.IsNullOrEmpty(userProfile))
{
    Console.Error.WriteLine("could not determine the user profile; pass --root");
    return 2;
}

string temp = root is null
    ? Path.GetTempPath()
    : Path.Combine(userProfile, "AppData", "Local", "Temp");

var variables = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
foreach (System.Collections.DictionaryEntry e in Environment.GetEnvironmentVariables())
{
    if (e.Key is string k && e.Value is string v) variables[k] = v;
}

var env = WindowsEnvironment.FromProfile(userProfile, temp, variables);
string rules = rulesDir ?? RuleLoader.BundledRulesDirectory;

Console.WriteLine($"Scanning (read-only) {userProfile}");
Console.WriteLine($"Rules: {rules}");
Console.WriteLine();

var roots = new[] { userProfile };
var extraScanners = new List<IScanner>
{
    new WorktreeScanner(roots),
    new ArtifactScanner(roots),
    new ModelWeightsScanner(),
    new DockerScanner(),
};
var adjusters = new List<IItemAdjuster>
{
    new InUseAdjuster(RestartManagerInUseProbe.Instance),
};
// Resolve junctions/reparse points to the real path before the guard checks them (issue #174).
var engine = ScanEngine.CreateDefault(env, rules, extraScanners: extraScanners, adjusters: adjusters,
    resolver: Win32PathResolver.Instance);

ScanResult? result = null;
await foreach (var ev in engine.ScanAsync())
{
    switch (ev)
    {
        case ScanFinished f: result = f.Result; break;
        case ScanCancelled c: result = c.Result; break;
        case ScanWarned w: Console.Error.WriteLine($"warning: {w.Warning.Message}"); break;
    }
}

if (result is null)
{
    Console.Error.WriteLine("scan produced no result");
    return 1;
}

if (json)
{
    Console.WriteLine(JsonSerializer.Serialize(result, DiskKeeperJson.Options));
    return 0;
}

var items = result.Items.OrderByDescending(i => i.SizeAllocated).ToList();
Console.WriteLine($"{"TIER",-7} {"SIZE",12}  {"TOOL",-16} PATH");
foreach (var item in items)
    Console.WriteLine($"{item.Tier,-7} {HumanBytes(item.SizeAllocated),12}  {item.Tool.RawValue,-16} {item.Path}");

Console.WriteLine();
foreach (var tier in new[] { RiskTier.Safe, RiskTier.Review, RiskTier.Keep })
{
    var totals = result.TotalsByTier[tier];
    Console.WriteLine($"{tier,-7} {totals.ItemCount,4} items  {HumanBytes(totals.AllocatedBytes),12}");
}
Console.WriteLine($"{"TOTAL",-7} {result.Total.ItemCount,4} items  {HumanBytes(result.Total.AllocatedBytes),12}");
return 0;

static string HumanBytes(long bytes)
{
    string[] units = { "B", "KB", "MB", "GB", "TB" };
    double n = bytes;
    int u = 0;
    while (n >= 1024 && u < units.Length - 1) { n /= 1024; u++; }
    return u == 0 ? $"{bytes} B" : $"{n:0.0} {units[u]}";
}
