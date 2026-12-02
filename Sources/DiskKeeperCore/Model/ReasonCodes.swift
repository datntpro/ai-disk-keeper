import Foundation

/// A command-line tool Core reads from. Brand names are never translated.
public enum ExternalTool: String, Sendable, Hashable, CaseIterable {
    case orca, gh, git
    public var displayName: String {
        switch self {
        case .orca: "Orca"
        case .gh: "GitHub CLI (gh)"
        case .git: "git"
        }
    }
}

/// Why a list or lookup that comes from outside (Orca's worktree list, `gh pr list`) is not available. Typed so the UI
/// words it in the app's language; `englishText` is for logs and the CLI only and must never be shown in the UI.
public enum SourceUnavailableReason: Sendable, Hashable {
    case disabled
    case notGitHubRemote
    case noLookup
    case noCachedLookup
    case mergedPRHasNoHead
    case cancelled
    case notInstalled(ExternalTool)
    case exitedWithStatus(ExternalTool, Int32)
    case outputTooLarge(ExternalTool)
    case outputUnreadable(ExternalTool)
    case reportedError(ExternalTool)
    case noWorktreesInOutput
    case couldNotRun(ExternalTool)

    public var englishText: String {
        switch self {
        case .disabled: "disabled"
        case .notGitHubRemote: "origin is not a GitHub repository"
        case .noLookup: "no lookup"
        case .noCachedLookup: "no cached PR lookup"
        case .mergedPRHasNoHead: "merged PR has no head commit"
        case .cancelled: "cancelled"
        case .notInstalled(let t): "\(t.displayName) is not installed"
        case .exitedWithStatus(let t, let s): "\(t.rawValue) exited with status \(s)"
        case .outputTooLarge(let t): "\(t.rawValue) output too large"
        case .outputUnreadable(let t): "\(t.rawValue) output could not be read"
        case .reportedError(let t): "\(t.rawValue) reported an error"
        case .noWorktreesInOutput: "output has no worktrees"
        case .couldNotRun(let t): "\(t.rawValue) could not run"
        }
    }

    /// One value of every case, for tests that every reason has copy in every language.
    public static let allSamples: [SourceUnavailableReason] = [
        .disabled, .notGitHubRemote, .noLookup, .noCachedLookup, .mergedPRHasNoHead, .cancelled,
        .noWorktreesInOutput,
    ] + ExternalTool.allCases.flatMap { t -> [SourceUnavailableReason] in
        [.notInstalled(t), .exitedWithStatus(t, 1), .outputTooLarge(t), .outputUnreadable(t), .reportedError(t), .couldNotRun(t)]
    }
}

/// Why a worktree stopped being safe to clean between the plan and the removal. Encoded as one string, so audit lines
/// written before this type existed (free text) still decode: unknown text becomes `.legacy`.
public enum WorktreeBlockReason: Codable, Sendable, Hashable {
    case notDirectory, notLinkedWorktree, gitStateUnreadable, cancelled, cannotListWorktrees, notRegistered, headUnknown, notEligible
    /// Text from an older audit line, or a git message. Technical; the UI shows it only as a detail.
    case legacy(String)

    private static let fixed: [(String, WorktreeBlockReason)] = [
        ("notDirectory", .notDirectory), ("notLinkedWorktree", .notLinkedWorktree), ("gitStateUnreadable", .gitStateUnreadable),
        ("cancelled", .cancelled), ("cannotListWorktrees", .cannotListWorktrees), ("notRegistered", .notRegistered),
        ("headUnknown", .headUnknown), ("notEligible", .notEligible),
    ]
    public static let allFixed: [WorktreeBlockReason] = fixed.map(\.1)

    public var code: String {
        if case .legacy(let s) = self { return s }
        return Self.fixed.first { $0.1 == self }?.0 ?? "notEligible"
    }

    public var englishText: String {
        switch self {
        case .notDirectory: "Not a directory"
        case .notLinkedWorktree: "Not a valid linked git worktree"
        case .gitStateUnreadable: "Could not read git state"
        case .cancelled: "Cancelled"
        case .cannotListWorktrees: "Could not list worktrees"
        case .notRegistered: "Worktree is no longer registered in git"
        case .headUnknown: "HEAD is unknown"
        case .notEligible: "Worktree is not eligible for safe removal"
        case .legacy(let s): s
        }
    }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        self = Self.fixed.first { $0.0 == s }?.1 ?? .legacy(s)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(code)
    }
}
