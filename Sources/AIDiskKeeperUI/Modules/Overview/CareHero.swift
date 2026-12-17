import DiskKeeperCore
import SwiftUI

/// The Care Scan card: the round primary button, the headline number, one sentence for the state, and the phase chips.
struct CareHero: View {
    enum RingStyle: Equatable { case sweep, `static` }

    let model: CareScanModel
    let storage: StorageModel?
    let showFirstRunNote: Bool
    let onReview: () -> Void
    let onCleanSafe: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The prominent "Clean Safe" button's title, with exactly the bytes it pre-selects; nil while there is nothing
    /// to clean (before, scanning, stopped, or no Safe items), when the small disabled button stands in.
    static func cleanSafeTitle(_ model: CareScanModel) -> String? {
        let bytes = model.safeBulkBytes
        guard model.phase == .results, bytes > 0 else { return nil }
        return OverviewCopy.cleanSafeCTA(Formatting.bytes(bytes))
    }

    /// Over this much in the Trash earns a note under the Care results (never part of the headline).
    static let trashNoteThreshold: Int64 = 1_000_000_000

    /// "X GB is already in the Trash; emptying it in Finder frees it", or nil below the threshold or while unmeasured.
    /// The Trash is never counted in the headline: the app does not empty it.
    static func trashNote(_ overview: StorageOverview?) -> String? {
        guard let overview else { return nil }
        let bytes = ([overview.trash] + overview.externalTrashes).reduce(Int64(0)) { $0 + ($1.allocatedBytes ?? 0) }
        guard bytes >= trashNoteThreshold else { return nil }
        return OverviewCopy.trashNote(Formatting.bytes(bytes))
    }

    /// Under Reduce Motion there is no sweep: a static ring with the percentage as text.
    static func ringStyle(reduceMotion: Bool) -> RingStyle { reduceMotion ? .static : .sweep }

    private var eyebrow: String {
        switch model.phase {
        case .before: OverviewCopy.eyebrowBefore
        case .scanning: OverviewCopy.eyebrowScanning
        case .results, .stopped: OverviewCopy.eyebrowResults
        }
    }

    private var headline: String {
        switch model.phase {
        case .before: storage?.freeBytes.map { OverviewCopy.free(Formatting.bytes($0)) } ?? OverviewCopy.eyebrowBefore
        case .scanning: OverviewCopy.found(Formatting.bytes(model.foundBytes))
        case .results, .stopped: Formatting.bytes(model.safeBytes)
        }
    }

    /// The number the headline animates on.
    private var headlineValue: Int64 {
        switch model.phase {
        case .before: storage?.freeBytes ?? 0
        case .scanning: model.foundBytes
        case .results, .stopped: model.safeBytes
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .before: OverviewCopy.subtitleBefore
        case .scanning:
            OverviewCopy.subtitleScanning(Self.stageName(Self.currentStage(model.stages, model.stageState)))
        case .results, .stopped:
            OverviewCopy.subtitleResults(safe: Formatting.bytes(model.totals?.safeBytes ?? 0),
                                         review: Formatting.bytes(model.totals?.reviewBytes ?? 0),
                                         keep: Formatting.bytes(model.totals?.keepBytes ?? 0))
        }
    }

    /// The stage to name while scanning: the running one, else the next pending one (between stages), else the last.
    static func currentStage(_ stages: [CareStage], _ state: [CareStage: CareStageState]) -> CareStage {
        if let running = stages.first(where: { if case .running = state[$0] { true } else { false } }) { return running }
        return stages.first { (state[$0] ?? .pending) == .pending } ?? stages.last ?? .rules
    }

    static func stageName(_ stage: CareStage) -> String {
        switch stage {
        case .rules: OverviewTarget.chipTitle(.aiTools)
        case .index: loc("care.stage.index", "your files")
        case .largeOld: OverviewTarget.chipTitle(.largeOld)
        case .duplicates: OverviewTarget.chipTitle(.duplicates)
        case .apps: OverviewTarget.chipTitle(.apps)
        case .startup: OverviewTarget.chipTitle(.startup)
        }
    }

    var body: some View {
        SectionCard(padding: ADKTheme.Spacing.xl) {
            HStack(alignment: .top, spacing: ADKTheme.Spacing.xl) {
                PrimaryButton(model: model, reduceMotion: reduceMotion, onReview: onReview)
                VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) {
                    Text(eyebrow).font(.caption.weight(.semibold)).foregroundStyle(.adkAccent).textCase(nil)
                    HeroNumberText(headline)
                        .contentTransition(.numericText())
                        .animation(StrataMotion.animation(reduceMotion: reduceMotion), value: headlineValue)
                    Text(subtitle).font(.callout).foregroundStyle(.adkText2).fixedSize(horizontal: false, vertical: true)
                    // Right under the number the eye lands on; side by side, or stacked when narrow.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: ADKTheme.Spacing.md) { cleanSafeRow }
                        VStack(alignment: .leading, spacing: ADKTheme.Spacing.sm) { cleanSafeRow }
                    }
                    .padding(.vertical, ADKTheme.Spacing.xs)
                    if showFirstRunNote {
                        Text(loc("index.gate.message", "AI Disk Keeper reads folder sizes only, never file contents. macOS may ask for access to Desktop, Documents and Downloads; if you decline, those folders are shown as locked."))
                            .font(.caption).foregroundStyle(.adkText3).fixedSize(horizontal: false, vertical: true)
                    }
                    CarePhaseChips(model: model)
                        .padding(.top, ADKTheme.Spacing.xs)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(.adkAccentSoft.opacity(0.35), in: RoundedRectangle(cornerRadius: ADKTheme.Radius.lg))
    }

    struct CleanSafeCTA: View {
        let title: String
        let defaultAction: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Label(title, systemImage: "sparkles").lineLimit(1).minimumScaleFactor(0.85)
            }
            // Not `.borderedProminent`: AppKit would draw a white label on the light dark-mode accent.
            // Return only opens the dry-run sheet; the sheet's confirm has its own shortcut.
            .adkProminentButton(defaultAction: defaultAction)
            .controlSize(.large)
            .accessibilityHint(OverviewCopy.cleanSafeHint)
        }
    }

    @ViewBuilder private var cleanSafeRow: some View {
        if let title = Self.cleanSafeTitle(model) {
            CleanSafeCTA(title: title, defaultAction: !model.startFailed, action: onCleanSafe)
        } else {
            Button(OverviewCopy.cleanSafe, action: onCleanSafe).disabled(true)
        }
        if model.phase == .stopped {
            Label(OverviewCopy.stopped, systemImage: "pause.circle").font(.caption.weight(.medium))
                .foregroundStyle(.adkReviewInk)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.adkReviewSoft, in: Capsule())
        }
        if model.phase == .results, let line = model.growthLine {
            Label(line, systemImage: "chart.line.uptrend.xyaxis").font(.caption).foregroundStyle(.adkText2)
        }
        if model.phase == .results, let note = Self.trashNote(storage?.overview) {
            HStack(spacing: ADKTheme.Spacing.sm) {
                Label(note, systemImage: "trash").font(.caption).foregroundStyle(.adkText2)
                    .fixedSize(horizontal: false, vertical: true)
                Button(OverviewCopy.trashOpen) { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) }
                    .controlSize(.small)
            }
        }
    }

    /// The 88 pt circle: Scan (⌘R), Stop (Esc) while scanning, Review with the reviewable bytes in the results.
    private struct PrimaryButton: View {
        let model: CareScanModel
        let reduceMotion: Bool
        let onReview: () -> Void
        @Environment(\.adkIncreasedContrast) private var increasedContrast

        var body: some View {
            let action = model.primaryAction
            roundButton(action)
                .accessibilityLabel(label(action))
                .animation(StrataMotion.animation(reduceMotion: reduceMotion), value: model.progressFraction)
        }

        /// Esc stops the scan only while one is running.
        @ViewBuilder private func roundButton(_ action: CareScanModel.PrimaryAction) -> some View {
            if action == .stop {
                face(action).keyboardShortcut(.cancelAction)
            } else {
                face(action)
            }
        }

        private func face(_ action: CareScanModel.PrimaryAction) -> some View {
            // In the results the circle only scrolls, so it steps back and leaves the accent fill to "Clean Safe".
            let isReview = if case .review = action { true } else { false }
            return Button { perform(action) } label: {
                VStack(spacing: 1) {
                    Text(title(action)).font(.headline)
                    Text(caption(action)).font(.caption2).opacity(0.85).lineLimit(1).minimumScaleFactor(0.6)
                }
                .foregroundStyle(isReview ? .adkAccent : .adkOnAccent)
                .frame(width: 88, height: 88)
                .background(isReview ? .adkAccentSoft : .adkAccent, in: Circle())
                .overlay { ring }
                .overlay { if increasedContrast { Circle().strokeBorder(.adkLineStrong, lineWidth: 2) } }
            }
            .buttonStyle(.plain)
        }

        @ViewBuilder private var ring: some View {
            if model.phase == .scanning, CareHero.ringStyle(reduceMotion: reduceMotion) == .sweep {
                Circle().trim(from: 0, to: max(0.02, model.progressFraction))
                    .stroke(.adkOnAccent.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(5)
            } else if model.phase == .scanning {
                Circle().strokeBorder(.adkOnAccent.opacity(0.5), lineWidth: 3).padding(5)   // static ring
            }
        }

        private func perform(_ action: CareScanModel.PrimaryAction) {
            switch action {
            case .scan: model.start()
            case .stop: model.stop()
            case .review: onReview()
            }
        }

        private func title(_ action: CareScanModel.PrimaryAction) -> String {
            switch action {
            case .scan: OverviewCopy.buttonScan
            case .stop: OverviewCopy.buttonStop
            case .review: OverviewCopy.buttonReview
            }
        }

        private func caption(_ action: CareScanModel.PrimaryAction) -> String {
            switch action {
            case .scan: "⌘R"
            case .stop:
                CareHero.ringStyle(reduceMotion: reduceMotion) == .static
                    ? Formatting.count(Int((model.progressFraction * 100).rounded())) + "%" : "Esc"
            case .review(let bytes): Formatting.bytes(bytes)
            }
        }

        private func label(_ action: CareScanModel.PrimaryAction) -> String {
            switch action {
            case .scan: OverviewCopy.a11yScan
            case .stop: OverviewCopy.a11yStop
            case .review(let bytes): OverviewCopy.a11yReview(Formatting.bytes(bytes))
            }
        }
    }
}
