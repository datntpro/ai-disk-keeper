import Foundation
import XCTest

/// Source-grep guard: UI sources draw colour and corner radius from the `adk` tokens, not raw literals.
/// A match outside the allow-lists below fails the test. To add an exception, name the file and say why.
final class TokenLintTests: XCTestCase {
    /// The token files themselves define the raw values.
    static let tokenFiles: Set<String> = ["StrataPalette.swift", "ADKColor.swift", "ADKElevation.swift"]

    /// Raw colour constructors. Allowed only in `tokenFiles` and in the files named here.
    static let colorLiteral = #"Color\((red:|hex|\.sRGB|white:)|NSColor\((srgbRed|red:|white:)"#
    static let colorLiteralAllowed: Set<String> = [
        "DiskMapCanvas.swift",   // converts DiskKeeperCore map RGBA (layout-computed colours) to Color
    ]

    /// `.white` / `.black`. Menu-bar and glyph renderers draw black template images by design.
    static let whiteBlack = #"\.(white|black)\b"#
    static let whiteBlackAllowed: Set<String> = [
        "DiskMapCanvas.swift",       // 1 pt white inner focus ring on a map tile
        "DiskMapTooltip.swift",      // tooltip drop shadow
        "MenuBarLabelRenderer.swift",// template image, tinted by the system
        "StrataGlyph.swift",         // template image, tinted by the system
    ]

    /// Named system colours that stand in for a token.
    static let systemColor = #"Color\.(secondary|primary|orange|red|green|blue|yellow|gray|purple|pink|teal|indigo|brown|mint|cyan)\b"#
    static let systemColorAllowed: Set<String> = [
        "MenuBarPopover.swift",  // shortcut: Color.secondary in a ternary; move to .adkText2 with the menu-bar restyle (P4-MB-1)
        "QuitAppBadge.swift",    // shortcut: system orange; move to the Review tier with the Uninstaller restyle (P3-UN-1)
    ]

    /// Numeric `cornerRadius:`. A value on the `ADKTheme.Radius` scale must use the token; an off-scale value must be
    /// listed here for its file. shortcut: off-scale radii kept to avoid a visible change in P0, fold into the scale later.
    static let radiusLiteral = #"cornerRadius:\s*([0-9]+(?:\.[0-9]+)?)"#
    static let radiusScale: Set<String> = ["6", "10", "14", "20"]
    static let radiusAllowed: [String: Set<String>] = [
        "FDABanner.swift": ["8"], "QuitAppBadge.swift": ["8"], "SystemMonitorSection.swift": ["8"],
        "DockerStatusCard.swift": ["8"], "BuildCachesModule.swift": ["8"],
        "Sparkline.swift": ["1.5", "3"], "TierGlyph.swift": ["1.5"], "StrataBar.swift": ["9"],
        "StrataGallery.swift": ["4"], "DiskMapView.swift": ["2"], "DiskMapInspector.swift": ["2"],
    ]

    /// Returns one message per violation in `text`, treating it as the contents of the file named `file`.
    static func violations(in text: String, file: String) -> [String] {
        if tokenFiles.contains(file) { return [] }
        var out: [String] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.range(of: "//").map { String(raw[..<$0.lowerBound]) } ?? raw
            func hits(_ pattern: String) -> [NSTextCheckingResult] {
                let re = try! NSRegularExpression(pattern: pattern)
                return re.matches(in: line, range: NSRange(line.startIndex..., in: line))
            }
            if !hits(colorLiteral).isEmpty, !colorLiteralAllowed.contains(file) {
                out.append("\(file):\(i + 1) raw colour literal; use an adk token")
            }
            if !hits(whiteBlack).isEmpty, !whiteBlackAllowed.contains(file) {
                out.append("\(file):\(i + 1) .white/.black; use an adk token")
            }
            if !hits(systemColor).isEmpty, !systemColorAllowed.contains(file) {
                out.append("\(file):\(i + 1) system colour; use an adk token")
            }
            for m in hits(radiusLiteral) {
                let value = String(line[Range(m.range(at: 1), in: line)!])
                if radiusScale.contains(value) {
                    out.append("\(file):\(i + 1) cornerRadius \(value) is on the scale; use ADKTheme.Radius")
                } else if !(radiusAllowed[file]?.contains(value) ?? false) {
                    out.append("\(file):\(i + 1) cornerRadius \(value) is a raw literal; use ADKTheme.Radius")
                }
            }
        }
        return out
    }

    private var uiRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/AIDiskKeeperUI")
    }

    func testNoRawLiteralsInUISources() throws {
        let files = FileManager.default.enumerator(at: uiRoot, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 100)
        var found: [String] = []
        for f in files {
            found += Self.violations(in: try String(contentsOf: f, encoding: .utf8), file: f.lastPathComponent)
        }
        XCTAssertTrue(found.isEmpty, found.joined(separator: "\n"))
    }

    /// Every allow-list entry must still be needed, so the lists shrink as code migrates.
    func testAllowListsHaveNoStaleEntries() throws {
        let files = FileManager.default.enumerator(at: uiRoot, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        var text: [String: String] = [:]
        for f in files { text[f.lastPathComponent, default: ""] += try String(contentsOf: f, encoding: .utf8) }
        func has(_ pattern: String, in file: String) -> Bool {
            text[file]?.range(of: pattern, options: .regularExpression) != nil
        }
        for f in Self.colorLiteralAllowed { XCTAssertTrue(has(Self.colorLiteral, in: f), "stale colour allow: \(f)") }
        for f in Self.whiteBlackAllowed { XCTAssertTrue(has(Self.whiteBlack, in: f), "stale white/black allow: \(f)") }
        for f in Self.systemColorAllowed { XCTAssertTrue(has(Self.systemColor, in: f), "stale system-colour allow: \(f)") }
        for (f, values) in Self.radiusAllowed {
            for v in values { XCTAssertTrue(has("cornerRadius:\\s*\(NSRegularExpression.escapedPattern(for: v))\\b", in: f), "stale radius allow: \(f) \(v)") }
        }
    }

    func testRulesCatchLiterals() {
        XCTAssertEqual(Self.violations(in: "Color(red: 1, green: 0, blue: 0)", file: "X.swift").count, 1)
        XCTAssertEqual(Self.violations(in: "Text(\"a\").foregroundStyle(.white)", file: "X.swift").count, 1)
        XCTAssertEqual(Self.violations(in: ".background(Color.orange)", file: "X.swift").count, 1)
        XCTAssertEqual(Self.violations(in: "RoundedRectangle(cornerRadius: 10)", file: "X.swift").count, 1)   // on scale
        XCTAssertEqual(Self.violations(in: "RoundedRectangle(cornerRadius: 7)", file: "X.swift").count, 1)    // off scale
        XCTAssertTrue(Self.violations(in: "RoundedRectangle(cornerRadius: ADKTheme.Radius.md)", file: "X.swift").isEmpty)
        XCTAssertTrue(Self.violations(in: ".foregroundStyle(.adkText) // not .white", file: "X.swift").isEmpty)
        XCTAssertTrue(Self.violations(in: "Color(red: 1, green: 0, blue: 0)", file: "StrataPalette.swift").isEmpty)
    }

    /// `.borderedProminent` is drawn by AppKit and ignores the label colour (white on light teal in dark mode, ~2:1).
    func testNoSystemProminentButtonStyle() throws {
        let files = FileManager.default.enumerator(at: uiRoot, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        var found: [String] = []
        for f in files {
            for (i, raw) in try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let line = raw.range(of: "//").map { String(raw[..<$0.lowerBound]) } ?? raw
                if line.contains(".buttonStyle(.borderedProminent)") {
                    found.append("\(f.lastPathComponent):\(i + 1) use ADKProminentButtonStyle")
                }
            }
        }
        XCTAssertTrue(found.isEmpty, found.joined(separator: "\n"))
    }
}
