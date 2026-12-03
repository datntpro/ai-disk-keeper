import DiskKeeperCore
import SwiftUI

/// The suite sidebar: sections fed by `ModuleRegistry`, then the original By tool / By category browsing
/// inside AI Workspace. Computes badges from `scan.totals`; never iterates `scan.items`.
struct SidebarView: View {
    let ctx: ModuleContext
    @SceneStorage("sidebar.collapsedSections") private var collapsedRaw = ""
    @SceneStorage("sidebar.byTool.expanded") private var byToolExpanded = true
    @SceneStorage("sidebar.byCategory.expanded") private var byCategoryExpanded = true

    private var scan: ScanViewModel { ctx.scan }

    var body: some View {
        @Bindable var navigation = ctx.suite.navigation
        let sections = ModuleRegistry.sections(includeDisabled: ModuleRegistry.showsUnbuilt)
        // The footer sits below the list, not in a `safeAreaInset`: on macOS 26 rows scrolled visibly under the gauge.
        VStack(spacing: 0) {
            List(selection: $navigation.selection) {
                ForEach(sections, id: \.0) { section, modules in
                    if let title = section.title {
                        Section(title, isExpanded: expanded(section)) { rows(section, modules) }
                    } else {
                        Section { rows(section, modules) }
                    }
                }
            }
            .listStyle(.sidebar)
            SidebarFooter(ctx: ctx)
        }
    }

    @ViewBuilder private func rows(_ section: ModuleSection, _ modules: [ModuleDescriptor]) -> some View {
        ForEach(modules, id: \.id) { module in
            moduleRow(module).tag(SidebarSelection(module: module.id))
        }
        if section == .aiWorkspace { browseGroups }
        if section == .activity, !scan.warnings.isEmpty {
            Label(loc("sidebar.warnings", "Warnings (\(scan.warnings.count))"), systemImage: "exclamationmark.circle")
                .tag(SidebarSelection.warnings)
        }
    }

    @ViewBuilder private var browseGroups: some View {
        let totals = scan.totals
        let tools = totals.byTool.sorted { $0.value.allocatedBytes != $1.value.allocatedBytes ? $0.value.allocatedBytes > $1.value.allocatedBytes : $0.key < $1.key }
        let cats = totals.byCategory.sorted { $0.value.allocatedBytes != $1.value.allocatedBytes ? $0.value.allocatedBytes > $1.value.allocatedBytes : $0.key.rawValue < $1.key.rawValue }
        DisclosureGroup(loc("sidebar.byTool", "By tool"), isExpanded: $byToolExpanded) {
            ForEach(tools, id: \.key) { tool, t in
                row(tool.uiName, tool.uiSymbol, t.allocatedBytes).tag(SidebarSelection.tool(tool))
            }
        }
        DisclosureGroup(loc("sidebar.byCategory", "By category"), isExpanded: $byCategoryExpanded) {
            ForEach(cats, id: \.key) { cat, t in
                row(cat.uiName, "folder", t.allocatedBytes).tag(SidebarSelection.category(cat))
            }
        }
    }

    private func moduleRow(_ module: ModuleDescriptor) -> some View {
        let badge = ModuleRegistry.provider(for: module.id).badge(ctx)
        let label = Label {
            Text(module.title)
        } icon: {
            Image(systemName: module.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(.adkAccent)
        }
        // A row with no badge (Overview, History) IS the Label: wrapping a lone Label in `.combine` collapsed its
        // text to a 0x0 static text in the accessibility tree. Only a row with a badge needs combining.
        return Group {
            if let badge {
                HStack {
                    label
                    Spacer()
                    Text(badge.text).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(loc("module.row.a11y", "\(module.title), \(badge.a11yText)"))
            } else {
                label
            }
        }
    }

    private func row(_ title: String, _ symbol: String, _ bytes: Int64) -> some View {
        HStack {
            Label(title, systemImage: symbol).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            Text(Formatting.bytes(bytes)).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).fixedSize().layoutPriority(1)
        }
        .help(title)
        .accessibilityElement(children: .combine)
    }

    private func expanded(_ section: ModuleSection) -> Binding<Bool> {
        let key = String(section.rawValue)
        return Binding(
            get: { !collapsedRaw.split(separator: ",").contains(Substring(key)) },
            set: { open in
                var set = Set(collapsedRaw.split(separator: ",").map(String.init))
                if open { set.remove(key) } else { set.insert(key) }
                collapsedRaw = set.sorted().joined(separator: ",")
            })
    }
}
