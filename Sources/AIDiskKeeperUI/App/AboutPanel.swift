import AppKit
import Foundation

@MainActor
enum AboutPanel {
    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: options())
        NSApp.activate()
    }

    /// The standard panel draws "Version <applicationVersion> (<version>)", so the build goes in `.version` only; putting
    /// it in both (or leaving `.version` to default) showed it twice. An `ADKReleaseLabel` Info.plist key
    /// (e.g. "1.0.0-rc.1") replaces the short version when present.
    static func options(info: [String: Any]? = Bundle.main.infoDictionary) -> [NSApplication.AboutPanelOptionKey: Any] {
        let label = (info?["ADKReleaseLabel"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let short = label ?? (info?["CFBundleShortVersionString"] as? String) ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return [.credits: credits(), .applicationVersion: short, .version: build]
    }

    static func credits() -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.paragraphSpacing = 4
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string: loc("about.beta", "Free public beta. Features marked PRO are free during the beta.") + "\n", attributes: base))
        out.append(NSAttributedString(string: loc("about.privacy", "No telemetry. Nothing leaves your Mac unless you turn on PR status (GitHub CLI).") + "\n", attributes: base))
        let links: [(String, URL)] = [
            (loc("about.link.license", "License"), AppLinks.license),
            (loc("about.link.privacy", "Privacy Policy"), AppLinks.privacy),
            (loc("about.link.source", "Source on GitHub"), AppLinks.repo),
        ]
        for (i, (title, url)) in links.enumerated() {
            var attrs = base
            attrs[.link] = url
            out.append(NSAttributedString(string: title, attributes: attrs))
            if i < links.count - 1 { out.append(NSAttributedString(string: "  ·  ", attributes: base)) }
        }
        return out
    }
}
