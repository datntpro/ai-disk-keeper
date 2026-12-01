import Foundation

/// Single home for every external URL the app opens. No networking: these are only handed to the browser.
public enum AppLinks {
    static let repo = URL(string: "https://github.com/datntpro/ai-disk-keeper")!
    static let releases = URL(string: "https://github.com/datntpro/ai-disk-keeper/releases/latest")!
    static let privacy = URL(string: "https://github.com/datntpro/ai-disk-keeper/blob/main/PRIVACY.md")!
    static let license = URL(string: "https://github.com/datntpro/ai-disk-keeper/blob/main/LICENSE")!
    static let newIssue = URL(string: "https://github.com/datntpro/ai-disk-keeper/issues/new")!

    static var all: [URL] { [repo, releases, privacy, license, newIssue] }
}
