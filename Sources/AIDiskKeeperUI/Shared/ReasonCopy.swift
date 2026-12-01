import DiskKeeperCore
import Foundation

// App-language wording for the typed reasons Core returns (see Core `ReasonCodes.swift`). Core's `englishText` is for
// logs and the CLI; nothing here reads it. Exhaustive switches: a new case can't ship without copy.

extension SourceUnavailableReason {
    var uiText: String {
        switch self {
        case .disabled: loc("reason.src.disabled", "turned off")
        case .notGitHubRemote: loc("reason.src.notGitHubRemote", "this project's origin isn't on GitHub")
        case .noLookup: loc("reason.src.noLookup", "no lookup was made")
        case .noCachedLookup: loc("reason.src.noCachedLookup", "no saved result yet")
        case .mergedPRHasNoHead: loc("reason.src.noHead", "the merged pull request has no commit to compare")
        case .cancelled: loc("reason.src.cancelled", "cancelled")
        case .notInstalled(let t): loc("reason.src.notInstalled", "\(t.displayName) isn't installed")
        case .exitedWithStatus(let t, let s): loc("reason.src.exitStatus", "\(t.displayName) stopped with an error (code \(String(s)))")
        case .outputTooLarge(let t): loc("reason.src.tooLarge", "\(t.displayName) returned too much data")
        case .outputUnreadable(let t): loc("reason.src.unreadable", "\(t.displayName) returned data that couldn't be read")
        case .reportedError(let t): loc("reason.src.reportedError", "\(t.displayName) reported an error")
        case .noWorktreesInOutput: loc("reason.src.noWorktrees", "the list has no worktrees")
        case .couldNotRun(let t): loc("reason.src.couldNotRun", "\(t.displayName) couldn't be started")
        }
    }
}

extension WorktreeBlockReason {
    var uiText: String {
        switch self {
        case .notDirectory: loc("reason.wt.notDirectory", "it is no longer a folder")
        case .notLinkedWorktree: loc("reason.wt.notLinked", "it is not a valid linked git worktree")
        case .gitStateUnreadable: loc("reason.wt.gitState", "git's state couldn't be read")
        case .cancelled: loc("reason.wt.cancelled", "the check was cancelled")
        case .cannotListWorktrees: loc("reason.wt.cannotList", "the worktree list couldn't be read")
        case .notRegistered: loc("reason.wt.notRegistered", "git no longer lists it")
        case .headUnknown: loc("reason.wt.headUnknown", "its current commit is unknown")
        case .notEligible: loc("reason.wt.notEligible", "it no longer passes the safety checks")
        case .legacy(let text): text   // older audit line or git's own text: technical, shown as written
        }
    }
}

extension RuleLoadError.Kind {
    var uiText: String {
        switch self {
        case .unreadableDirectory: loc("reason.rule.unreadableDirectory", "This rules folder couldn't be read.")
        case .unreadableFile: loc("reason.rule.unreadableFile", "This rule file couldn't be read.")
        case .fileTooLarge: loc("reason.rule.fileTooLarge", "This rule file is too large.")
        case .tooManyFiles: loc("reason.rule.tooManyFiles", "There are too many rule files; only the first ones were loaded.")
        case .invalidJSON: loc("reason.rule.invalidJSON", "This rule file isn't valid JSON.")
        case .unsupportedSchemaVersion: loc("reason.rule.schema", "This rule file uses a version that isn't supported.")
        case .unknownKey: loc("reason.rule.unknownKey", "This rule file has a setting that isn't recognized.")
        case .duplicateKey: loc("reason.rule.duplicateKey", "A setting appears twice in this rule file.")
        case .missingKey: loc("reason.rule.missingKey", "A required setting is missing.")
        case .typeMismatch: loc("reason.rule.typeMismatch", "A setting has the wrong type of value.")
        case .invalidValue: loc("reason.rule.invalidValue", "A setting has a value that isn't allowed.")
        case .invalidGlob: loc("reason.rule.invalidGlob", "A file pattern isn't valid.")
        case .invalidPathTemplate: loc("reason.rule.invalidPath", "A path isn't valid.")
        case .invalidRuleID: loc("reason.rule.invalidRuleID", "A rule id isn't valid.")
        case .duplicateRuleID: loc("reason.rule.duplicateRuleID", "A rule id is already used by another rule.")
        case .pathOutsideAllowedRoots: loc("reason.rule.outsideRoots", "A path is outside the folders rules may use.")
        case .protectedPathTarget: loc("reason.rule.protectedTarget", "A path points at a protected location and was skipped.")
        case .invalidProtectPattern: loc("reason.rule.invalidProtect", "A protection pattern isn't valid.")
        case .guardUnavailable: loc("reason.rule.guardUnavailable", "The safety guard isn't available, so no rules were loaded.")
        case .userTierCapped: loc("reason.rule.tierCapped", "Your rules can't mark items Safe; they were set to Review.")
        }
    }
}

/// A failed system call, worded in the app's language. The system's own text (in the system language) follows
/// as a secondary details line.
enum ErrorCopy {
    static func message(_ summary: String, _ error: Error) -> String {
        let detail = error.localizedDescription
        guard !detail.isEmpty else { return summary }
        return summary + "\n" + loc("err.details", "Details: \(detail)")
    }
}
