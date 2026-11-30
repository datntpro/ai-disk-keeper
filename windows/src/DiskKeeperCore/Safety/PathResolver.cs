namespace DiskKeeperCore.Safety;

/// <summary>
/// Resolves a path to its symlink/reparse-free form so the guard can check both the lexical and the
/// physical path. Implementations never write.
/// </summary>
public interface IPathResolver
{
    /// <summary>The resolved (reparse-free) absolute path, or the input itself when there is nothing to resolve.</summary>
    string Resolve(string path);
}

/// <summary>
/// A resolver that returns the lexically normalized input unchanged: it adds no symlink information.
/// shortcut: the real Windows resolver must call <c>GetFinalPathNameByHandle</c> (open with
/// <c>FILE_FLAG_OPEN_REPARSE_POINT</c>) and fail closed on an existing path it cannot resolve. Until that
/// lands, the guard checks the lexical form only; a caller can inject a real resolver through the ctor.
/// </summary>
public sealed class IdentityPathResolver : IPathResolver
{
    public static readonly IdentityPathResolver Instance = new();
    public string Resolve(string path) => WindowsPath.Lexical(path);
}
