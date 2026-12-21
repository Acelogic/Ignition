import SwiftUI

struct ContentView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    @EnvironmentObject var historyService: ActivityHistoryService
    @EnvironmentObject var healthMonitor: HealthMonitorService
    @EnvironmentObject var notificationService: NotificationService
    @State private var selectedAgentID: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    // Capture the saved ideals on creation rather than binding the live divider
    // measurement back into the layout while the user is dragging it.
    @State private var sidebarIdealWidth = IgnitionLayout.sidebarWidth
    @State private var agentListIdealWidth = IgnitionLayout.agentListWidth
    @State private var showingCreateSheet = false
    @State private var showingImportAlert = false
    @State private var importMessage = ""

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(selectedAgentID: $selectedAgentID)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    IgnitionLayout.saveSidebar(width)
                }
                .navigationSplitViewColumnWidth(
                    min: IgnitionLayout.sidebarMin,
                    ideal: sidebarIdealWidth,
                    max: IgnitionLayout.sidebarMax
                )
        } content: {
            if manager.selectedDomain != nil {
                AgentListView(selectedAgentID: $selectedAgentID)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        IgnitionLayout.saveAgentList(width)
                    }
                    .navigationSplitViewColumnWidth(
                        min: IgnitionLayout.agentListMin,
                        ideal: agentListIdealWidth,
                        max: IgnitionLayout.agentListMax
                    )
            } else {
                // Health dashboard takes full width
                Text("")
                    .navigationSplitViewColumnWidth(min: 0, ideal: 0, max: 0)
            }
        } detail: {
            Group {
                if manager.selectedDomain == nil {
                    HealthDashboardView()
                } else if let id = selectedAgentID,
                    let agent = manager.agents.first(where: {
                        $0.id == id && $0.domain == manager.selectedDomain
                    }) {
                    AgentDetailView(agent: agent)
                        .id(agent.id)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else {
                    EmptyDetailView()
                }
            }
            .animation(.smooth(duration: 0.25), value: selectedAgentID)
        }
        .onChange(of: manager.selectedDomain) { _, domain in
            if domain == nil {
                // Keep the last actual list width before switching to the dashboard.
                agentListIdealWidth = IgnitionLayout.agentListWidth
            }
        }
        .searchable(text: $manager.searchText, prompt: "Filter agents...")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("Create new agent")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Import Plists...") { importPlists() }
                    Button("Export Selected...") { exportSelected() }
                    Divider()
                    Button("Backup User Agents") { backupUserAgents() }
                } label: {
                    Image(systemName: "square.and.arrow.up.on.square")
                }
                .help("Import / Export")
            }
        }
        .sheet(isPresented: $showingCreateSheet) {
            CreateAgentView()
                .environmentObject(manager)
        }
        .alert("Import", isPresented: $showingImportAlert) {
            Button("OK") {}
        } message: {
            Text(importMessage)
        }
        .task {
            await manager.loadAllAgents()
        }
    }

    private func importPlists() {
        guard let imports = ImportExportService.importPlists() else { return }
        var imported = 0
        for item in imports {
            let path = AgentDomain.userAgents.path + "/\(item.suggestedLabel).plist"
            do {
                try PlistWriteService.create(item.dict, at: path)
                imported += 1
            } catch {
                // Skip duplicates
            }
        }
        importMessage = "Imported \(imported) of \(imports.count) agent(s)."
        showingImportAlert = true
        Task { await manager.loadAllAgents() }
    }

    private func exportSelected() {
        let agentsToExport = manager.selectedAgents.isEmpty ? manager.filteredAgents : manager.selectedAgents
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Choose export destination"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let exportURL = try ImportExportService.exportAgents(agentsToExport, to: url)
                NSWorkspace.shared.activateFileViewerSelecting([exportURL])
            } catch {
                importMessage = "Export failed: \(error.localizedDescription)"
                showingImportAlert = true
            }
        }
    }

    private func backupUserAgents() {
        do {
            let backupURL = try ImportExportService.backupUserAgents()
            importMessage = "Backed up to:\n\(backupURL.path)"
            showingImportAlert = true
        } catch {
            importMessage = "Backup failed: \(error.localizedDescription)"
            showingImportAlert = true
        }
    }
}

enum SidebarSelection: Hashable {
    case domain(AgentDomain)
    case healthDashboard
}

struct SidebarView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    @EnvironmentObject var healthMonitor: HealthMonitorService
    @Binding var selectedAgentID: String?
    @State private var isRefreshing = false
    @State private var sidebarSelection: SidebarSelection? = .domain(.userAgents)

    var body: some View {
        List(selection: $sidebarSelection) {
            Section {
                Label {
                    HStack {
                        Text("Health Dashboard")
                        Spacer()
                        if !healthMonitor.problemAgents.isEmpty {
                            Text("\(healthMonitor.problemAgents.count)")
                                .font(.caption)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.red, in: Capsule())
                        }
                    }
                } icon: {
                    Image(systemName: "heart.text.square")
                        .foregroundColor(.red)
                }
                .tag(SidebarSelection.healthDashboard)
            }

            Section("Domains") {
                ForEach(AgentDomain.allCases) { domain in
                    SidebarRow(domain: domain, count: manager.domainCounts[domain] ?? 0)
                        .tag(SidebarSelection.domain(domain))
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Ignition")
        .toolbar {
            ToolbarItem {
                Button {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        isRefreshing = true
                    }
                    Task {
                        await manager.loadAllAgents()
                        withAnimation(.easeInOut(duration: 0.3)) {
                            isRefreshing = false
                        }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                        .animation(
                            isRefreshing
                                ? .linear(duration: 0.8).repeatForever(autoreverses: false)
                                : .default,
                            value: isRefreshing
                        )
                }
                .help("Refresh all agents")
            }
        }
        .onChange(of: sidebarSelection) {
            syncSelection()
        }
        .onAppear {
            syncSelection()
        }
        .animation(.smooth, value: sidebarSelection)
    }

    private func syncSelection() {
        switch sidebarSelection {
        case .domain(let domain):
            manager.selectedDomain = domain
        case .healthDashboard:
            manager.selectedDomain = nil
        case nil:
            break
        }
    }
}

struct SidebarRow: View {
    let domain: AgentDomain
    let count: Int
    @State private var isHovered = false

    var body: some View {
        Label {
            HStack {
                Text(domain.rawValue)
                Spacer()
                Text("\(count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
        } icon: {
            Image(systemName: domain.icon)
                .foregroundColor(domain.isEditable ? .accentColor : .secondary)
                .scaleEffect(isHovered ? 1.15 : 1.0)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isHovered)
        }
        .onHover { isHovered = $0 }
    }
}

struct EmptyDetailView: View {
    @State private var flameScale: CGFloat = 0.9
    @State private var flameOpacity: Double = 0.3

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "flame")
                .font(.system(size: 64))
                .foregroundStyle(.tertiary)
                .scaleEffect(flameScale)
                .opacity(flameOpacity)
                .onAppear {
                    withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                        flameScale = 1.05
                        flameOpacity = 0.5
                    }
                }
            Text("Select an agent")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Choose a launch agent from the list to view its details")
                .font(.body)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Store sizes in points, not pixels, so the layout can be restored on Retina
// and non-Retina displays. Ignore collapsed/transient zero-size columns.
private enum IgnitionLayout {
    static let sidebarMin: CGFloat = 200
    static let sidebarMax: CGFloat = 420
    static let agentListMin: CGFloat = 350
    static let agentListMax: CGFloat = 1000
    private static let sidebarKey = "layout.sidebarWidth"
    private static let agentListKey = "layout.agentListWidth"

    static var sidebarWidth: CGFloat {
        read(sidebarKey, fallback: 250, min: sidebarMin, max: sidebarMax)
    }

    static var agentListWidth: CGFloat {
        read(agentListKey, fallback: 540, min: agentListMin, max: agentListMax)
    }

    static func saveSidebar(_ width: CGFloat) {
        save(width, key: sidebarKey, min: sidebarMin, max: sidebarMax)
    }

    static func saveAgentList(_ width: CGFloat) {
        save(width, key: agentListKey, min: agentListMin, max: agentListMax)
    }

    private static func read(_ key: String, fallback: CGFloat, min: CGFloat, max: CGFloat) -> CGFloat {
        guard let number = UserDefaults.standard.object(forKey: key) as? NSNumber else {
            return fallback
        }
        let width = CGFloat(number.doubleValue)
        guard width.isFinite, width >= min, width <= max else { return fallback }
        return width
    }

    private static func save(_ width: CGFloat, key: String, min: CGFloat, max: CGFloat) {
        guard width.isFinite, width >= min - 1 else { return }
        let clamped = Swift.min(max, Swift.max(min, width.rounded()))
        let defaults = UserDefaults.standard
        if defaults.double(forKey: key) != Double(clamped) {
            defaults.set(Double(clamped), forKey: key)
        }
    }
}
