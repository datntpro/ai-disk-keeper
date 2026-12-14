import DiskKeeperCore
import SwiftUI

public struct RootView: View {
    let env: AppEnvironment
    @State private var scan: ScanViewModel
    @State private var suite: SuiteModel
    @State private var query = ItemQuery()
    @State private var inspector = InspectorPick()
    @State private var list = ItemListModel()
    @State private var panes: WindowPanes
    @State private var cleanupSelection: SelectionModel

    public init(env: AppEnvironment) { self.init(models: AppModels(env: env)) }

    /// The app passes the models it shares with the menu bar; `init(env:)` builds its own (tests).
    public init(models: AppModels) { self.init(models: models, panes: WindowPanes()) }

    /// Tests pass `panes` to drive the side panes of a real window.
    init(models: AppModels, panes: WindowPanes) {
        _panes = State(initialValue: panes)
        env = models.env
        _scan = State(initialValue: models.scan)
        _suite = State(initialValue: models.suite)
        _cleanupSelection = State(initialValue: models.cleanupSelection)
    }

    /// The language revision is the view identity of the whole tree, so every `loc()` call re-runs after a switch.
    /// Model state lives in this view (outside the identity), so a language change keeps the scan results.
    public var body: some View {
        mainContent
            .sheet(item: Bindable(env.processControl).sheet) { kind in
                switch kind {
                case .confirm: ProcessControlConfirmSheet(model: env.processControl)
                case .recovery: ProcessRecoverySheet(model: env.processControl)
                }
            }
            .adkThemeRoot()
            .tint(.adkAccent)
            .id(env.settings.languageRevision)
            .environment(\.locale, L10n.locale)
    }

    private var selection: SidebarSelection { suite.navigation.selection }

    /// The Care Scan: ⌘R, Stop and the toolbar drive this; it feeds `scan` with the rule stage's events.
    private var care: CareScanModel { OverviewModule.careModel(env: env, scan: scan, suite: suite) }

    private var context: ModuleContext {
        ModuleContext(env: env, scan: scan, suite: suite, scanSelection: cleanupSelection, list: list,
                      query: $query, inspectedID: pickedID)
    }

    private var mainContent: some View {
        let ctx = context
        return NavigationSplitView {
            SidebarView(ctx: ctx)
                .navigationSplitViewColumnWidth(min: WindowLayout.sidebarMinWidth, ideal: WindowLayout.sidebarIdealWidth,
                                                max: WindowLayout.sidebarMaxWidth)
        } detail: {
            VStack(spacing: 0) {
                content(ctx)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .coordinateSpace(name: InspectorClearance.space)
                    .onPreferenceChange(InspectorClearanceKey.self) { value in withoutAnimation { panes.setClearance(value) } }
                    .background(FrameProbe { panes.contentProbe = $0 })
                    .overlay(alignment: .trailing) { if panes.overlayInspectorShown { overlayInspector(ctx) } }
                Divider()
                ScanStatusBar(scan: scan, care: care)
            }
            .frame(minWidth: WindowLayout.detailMinWidth)
        }
        .inspector(isPresented: dockedInspector) {
            inspector(ctx)
                .inspectorColumnWidth(min: WindowLayout.inspectorMinWidth, ideal: WindowLayout.inspectorIdealWidth,
                                      max: WindowLayout.inspectorMaxWidth)
        }
        .toolbar {
            ScanToolbar(scan: scan, care: care)
            CleanupToolbar(scan: scan, selection: cleanupSelection, holder: env.cleanup, onReview: startReview)
            ToolbarItem {
                Button { panes.setInspector(!panes.inspectorShown) } label: { Label(loc("toolbar.details", "Details"), systemImage: "sidebar.trailing") }
                    .help(loc("toolbar.details.help", "Show or hide the detail pane"))
                    .accessibilityLabel(loc("toolbar.details.a11y", "Toggle detail pane"))
            }
        }
        .frame(minWidth: WindowLayout.windowMinWidth, minHeight: WindowLayout.windowMinHeight)
        .background(WindowObserver { width in withoutAnimation { panes.windowResized(to: width) } })
        .focusedSceneValue(\.scanActions, ScanActions(
            canStart: !scan.isScanning && !care.isBusy, canStop: care.isBusy,
            start: { care.start() }, stop: { care.stop() }))
        .focusedSceneValue(\.suiteNavigation, SuiteNavigation(go: { suite.navigation.selection = SidebarSelection(module: $0) }))
        .onChange(of: suite.navigation.selection) { _, new in query.setScope(new) }
        .onChange(of: query) { _, _ in refreshList() }
        .onChange(of: scan.items.count) { _, _ in refreshList() }
        .onChange(of: scan.phase) { _, _ in refreshList() }
        .onChange(of: scan.scanGeneration) { _, _ in refreshList() }
        .onAppear { refreshList() }
        .onChange(of: scan.scanGeneration) { _, _ in inspector.clear() }
        // The shared inspector shows an item only in the list it was picked in. Arriving in another list drops the
        // selection, so its highlight is gone and the first click there is a real change that `Table` reports.
        .onChange(of: suite.navigation.selection) { _, new in inspector.navigated(to: new) }
        .onChange(of: scan.scanGeneration) { _, g in cleanupSelection.syncScanGeneration(g) }
        .sheet(isPresented: Binding(get: { suite.cleanup.isPresented },
                                    set: { if !$0 { suite.cleanup.dismiss() } })) {
            if let flow = suite.cleanup.flow {
                CleanupSheetContent(flow: flow, environment: env.pathEnvironment, coordinator: suite.cleanup)
                    .interactiveDismissDisabled(flow.isExecuting)
            }
        }
        .onChange(of: suite.cleanup.rescanRequests) { _, _ in care.start() }
        .onChange(of: scan.phase) { _, phase in announce(phase) }
        .onExitCommand { if care.isBusy { care.stop() } else if scan.isScanning { scan.cancelScan() } }
        .sheet(isPresented: Binding(get: { !env.settings.settings.hasCompletedOnboarding }, set: { _ in })) {
            OnboardingView(settings: env.settings,
                           onboarding: OnboardingModel(settings: env.settings) { scan.startScan() },
                           dismiss: {})
        }
    }

    /// Every pick records where it was made, even when the ID is unchanged: re-clicking the row that is already
    /// selected in a second list must still show it there (`onChange` would not fire for an equal ID).
    private var pickedID: Binding<ScanItem.ID?> {
        Binding(get: { inspector.id },
                set: { inspector.pick($0, in: suite.navigation.selection) })
    }

    /// The system also writes this binding when it collapses the column; in a narrow window that must not replace the
    /// user's wide-window choice.
    private var dockedInspector: Binding<Bool> {
        Binding(get: { panes.dockedInspectorShown },
                set: { shown in if !panes.isNarrow { panes.setInspector(shown) } })
    }

    /// The narrow window's inspector: floats over the trailing side of the module content (see `WindowPanes`).
    private func overlayInspector(_ ctx: ModuleContext) -> some View {
        inspector(ctx)
            .frame(width: WindowLayout.inspectorIdealWidth)
            .frame(maxHeight: .infinity)
            .background(.adkSurface)
            // Start below the module's own header controls (Refresh, Export…), as the module measured them.
            .padding(.top, panes.overlayClearance)
            .overlay(alignment: .leading) { Rectangle().fill(.adkLine).frame(width: ADKTheme.hairline) }
            .background(FrameProbe { panes.inspectorProbe = $0 })
    }

    /// A resize that moves the inspector between column and overlay lands in one layout pass.
    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    @ViewBuilder private func content(_ ctx: ModuleContext) -> some View {
        if let id = selection.moduleID {
            ModuleRegistry.provider(for: id).makeDetail(ctx)
        } else if case .warnings = selection {
            WarningsView(warnings: scan.warnings)
        } else {
            ScopedItemListView(ctx: ctx, scopeName: scopeName)
        }
    }

    /// A module may bring its own inspector; otherwise the shared item inspector.
    @ViewBuilder private func inspector(_ ctx: ModuleContext) -> some View {
        if let id = selection.moduleID, let custom = ModuleRegistry.provider(for: id).makeInspector(ctx) {
            custom
        } else {
            ItemDetailView(item: inspector.shown(in: selection).flatMap { scan.item(id: $0) }, settings: env.settings)
        }
    }

    private var scopeName: String? {
        switch selection {
        case .tool(let t): t.uiName
        case .category(let c): c.uiName
        default: nil
        }
    }

    private func startReview() {
        let selected = cleanupSelection.selectedItems(in: scan.items)
        suite.cleanup.review(selected) { trashed in
            care.cleanupFinished(trashed, selection: cleanupSelection)
        }
    }

    private func refreshList() { list.update(items: scan.items, query: query) }

    private func announce(_ phase: ScanViewModel.Phase) {
        // A Care Scan announces itself (with the Safe total) when it finishes; the rule stage ending is not the end.
        guard care.phase == .before else { return }
        let t = scan.totals.all
        switch phase {
        case .finished:
            AccessibilityNotification.Announcement(finishedAnnouncement(bytes: Formatting.bytes(t.allocatedBytes), count: t.itemCount)).post()
        case .cancelled:
            AccessibilityNotification.Announcement(loc("status.stopped", "Scan stopped. Results are partial.")).post()
        default: break
        }
    }
}

/// An empty AppKit view the size of what it is behind. SwiftUI's `.global` space can be per split column, so it
/// cannot show content hanging off the window; `convert(_:to: nil)` on this view can.
private struct FrameProbe: NSViewRepresentable {
    let register: @MainActor (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        register(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { register(view) }
}
