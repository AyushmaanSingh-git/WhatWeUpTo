import SwiftUI
import UniformTypeIdentifiers
import WhatWeUptoCore

enum ChecklistFilter: String, CaseIterable, Identifiable {
    case all = "All Unread"
    case deadline = "Deadlines"
    case todo = "To-Dos"
    case update = "Updates"
    case material = "Materials"
    case seen = "Seen"

    var id: String { rawValue }

    var kind: FeedItemKind? {
        switch self {
        case .deadline: return .deadline
        case .todo: return .todo
        case .update: return .update
        case .material: return .material
        case .all, .seen: return nil
        }
    }
}

@main
struct WhatWeUptoMacApp: App {
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup("WhatWeUpTo!") {
            ContentView(state: state)
                .frame(minWidth: 760, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
    }
}

struct ContentView: View {
    @Bindable var state: AppState
    @State private var selectedFilter: ChecklistFilter = .all
    @State private var showSetupSheet = false
    @State private var quickTodoTitle = ""
    @Namespace private var filterNamespace

    private var visibleItems: [FeedItem] {
        let base: [FeedItem]
        if selectedFilter == .seen {
            base = state.report.readFeedItems
        } else if let kind = selectedFilter.kind {
            base = state.report.unreadFeedItems.filter { $0.kind == kind }
        } else {
            base = state.report.unreadFeedItems
        }
        return base
    }

    var body: some View {
        ZStack {
            AmbientGlassBackground()

            VStack(spacing: 16) {
                headerBar
                filterBar
                quickAddBar
                checklistScroll
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 18)
        }
        .sheet(isPresented: $showSetupSheet) {
            SetupSheetView(state: state)
                .frame(minWidth: 620, minHeight: 560)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text("WhatWeUpTo!")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                    Text("\(state.report.unreadFeedItems.count) unread")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.indigo.opacity(0.25))
                        .clipShape(Capsule())
                }
                Text("Tracking since \(state.report.trackingStartedAt.formatted(date: .abbreviated, time: .shortened)) • \(state.statusMessage)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    Task { await state.syncNow() }
                } label: {
                    Label(state.isSyncing ? "Syncing..." : "Sync", systemImage: "arrow.triangle.2.circlepath")
                }
                .glassPillButton()
                .disabled(state.isSyncing)

                Button("Demo") {
                    Task { await state.loadDemo() }
                }
                .glassPillButton()

                Button {
                    state.toggleServer()
                } label: {
                    Label(state.serverRunning ? "Phone Live" : "Phone Web", systemImage: state.serverRunning ? "antenna.radiowaves.left.and.right" : "iphone")
                }
                .glassPillButton(tint: state.serverRunning ? .green : nil)

                Button {
                    showSetupSheet = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .glassPillButton()
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ChecklistFilter.allCases) { filter in
                    let isSelected = selectedFilter == filter
                    let count = countForFilter(filter)
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            selectedFilter = filter
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(filter.rawValue)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.white.opacity(isSelected ? 0.25 : 0.12))
                                    .clipShape(Capsule())
                            }
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassCapsule(highlighted: isSelected)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var quickAddBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle")
                .foregroundStyle(.secondary)
            TextField("Quick add personal reminder to checklist...", text: $quickTodoTitle)
                .textFieldStyle(.plain)
                .onSubmit { submitQuickTodo() }
            if !quickTodoTitle.isEmpty {
                Button("Add") { submitQuickTodo() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 14)
    }

    private var officialItems: [FeedItem] {
        visibleItems.filter { $0.groupKind == .official }
    }

    private var unofficialItems: [FeedItem] {
        visibleItems.filter { $0.groupKind == .unofficial }
    }

    private var checklistScroll: some View {
        ScrollView {
            if visibleItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: selectedFilter == .seen ? "tray" : "checkmark.seal")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary)
                    Text(selectedFilter == .seen ? "No read items yet" : "All caught up!")
                        .font(.headline)
                    Text(selectedFilter == .seen
                         ? "Items you click or mark as read move here."
                         : "Unseen messages stay safely in your checklist until you mark them as read. Click Sync, Load Demo, or configure WhatsApp in Setup.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 64)
                .liquidGlassCard(cornerRadius: 22)
            } else {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if !officialItems.isEmpty {
                        groupSection(
                            title: "Official",
                            systemImage: "checkmark.shield.fill",
                            tint: .cyan,
                            items: officialItems
                        )
                    }
                    if !unofficialItems.isEmpty {
                        groupSection(
                            title: "Unofficial",
                            systemImage: "bubble.left.and.bubble.right.fill",
                            tint: .purple,
                            items: unofficialItems
                        )
                    }
                }
                .animation(.spring(response: 0.36, dampingFraction: 0.82), value: visibleItems.map(\.id))
            }
        }
    }

    @ViewBuilder
    private func groupSection(title: String, systemImage: String, tint: Color, items: [FeedItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.headline)
                Text("\(items.count)")
                    .font(.caption2.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.22))
                    .foregroundStyle(tint)
                    .clipShape(Capsule())
                Spacer()
            }
            .padding(.horizontal, 4)

            ForEach(items) { item in
                ChecklistCard(
                    item: item,
                    isSeenView: selectedFilter == .seen,
                    onAction: {
                        Task {
                            if selectedFilter == .seen {
                                await state.markAsUnread(item.id)
                            } else {
                                await state.markAsRead(item.id)
                            }
                        }
                    }
                )
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)),
                        removal: .opacity.combined(with: .move(edge: .trailing)).combined(with: .scale(scale: 0.94))
                    )
                )
            }
        }
    }

    private func submitQuickTodo() {
        let title = quickTodoTitle
        quickTodoTitle = ""
        Task { await state.addManualTodo(title: title, subject: "Personal") }
    }

    private func countForFilter(_ filter: ChecklistFilter) -> Int {
        switch filter {
        case .all: return state.report.unreadFeedItems.count
        case .seen: return state.report.readFeedItems.count
        case .deadline, .todo, .update, .material:
            guard let k = filter.kind else { return 0 }
            return state.report.unreadFeedItems.filter { $0.kind == k }.count
        }
    }
}

struct ChecklistCard: View {
    let item: FeedItem
    let isSeenView: Bool
    let onAction: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button(action: onAction) {
                Image(systemName: isSeenView ? "arrow.uturn.backward.circle.fill" : (isHovering ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 22))
                    .foregroundStyle(isSeenView ? Color.secondary : (isHovering ? Color.green : Color.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .help(isSeenView ? "Restore to unread checklist" : "Mark as read & hide")

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ChipBadge(text: item.kind.label, color: colorForKind(item.kind))
                    ChipBadge(text: item.groupName, color: item.groupKind == .official ? .cyan : .purple)
                    ChipBadge(text: item.subject, color: .indigo)

                    Spacer()

                    if let due = item.dueText, !due.isEmpty {
                        Text("Due: \(due)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }

                Text(item.title)
                    .font(.headline)
                    .strikethrough(isSeenView)

                if !item.details.isEmpty {
                    Text(item.details)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }

                if let link = item.urlOrAttachment, let url = URL(string: link), link.hasPrefix("http") {
                    Link(link, destination: url)
                        .font(.caption)
                } else if let file = item.urlOrAttachment, !file.isEmpty {
                    Text(file)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 18)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    private func colorForKind(_ kind: FeedItemKind) -> Color {
        switch kind {
        case .deadline: return .orange
        case .todo: return .green
        case .update: return .blue
        case .material: return .teal
        }
    }
}

struct SetupSheetView: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var pickingGroup: GroupKind?
    @State private var groupSearchText = ""
    @State private var customBaselineDate = Date()

    private var enabledGroupCount: Int {
        state.config.monitoredGroups.filter(\.isEnabled).count
    }

    private var filteredGroups: [MonitoredGroup] {
        let query = groupSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return state.config.monitoredGroups }
        return state.config.monitoredGroups.filter { $0.name.lowercased().contains(query) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("WhatsApp Automated Connection (Folder-Only Access)") {
                    Text(state.whatsappStatus.summaryText)
                        .font(.caption)
                        .foregroundStyle(state.whatsappStatus.isReady ? .green : .orange)

                    if let granted = state.grantedFolderPath {
                        LabeledContent("Authorized Folder", value: granted)
                            .font(.caption)
                    }

                    HStack {
                        Button(state.grantedFolderPath == nil ? "Select WhatsApp Folder…" : "Change WhatsApp Folder…") {
                            state.chooseWhatsAppFolder()
                        }
                        .buttonStyle(.borderedProminent)

                        if state.grantedFolderPath != nil {
                            Button("Revoke Access", role: .destructive) {
                                state.revokeWhatsAppFolder()
                            }
                        }
                    }

                    Toggle("Auto-sync every \(state.config.syncIntervalSeconds)s", isOn: $state.config.autoSyncEnabled)

                    LabeledContent("Current Baseline", value: state.report.trackingStartedAt.formatted(date: .abbreviated, time: .shortened))

                    DatePicker(
                        "Custom Baseline",
                        selection: $customBaselineDate,
                        in: ...Date(),
                        displayedComponents: [.date, .hourAndMinute]
                    )

                    HStack(spacing: 8) {
                        Text("Quick backdate:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("1 Day Ago") { customBaselineDate = Date().addingTimeInterval(-86_400) }
                        Button("3 Days Ago") { customBaselineDate = Date().addingTimeInterval(-3 * 86_400) }
                        Button("7 Days Ago") { customBaselineDate = Date().addingTimeInterval(-7 * 86_400) }
                        Spacer()
                    }
                    .controlSize(.small)

                    HStack(spacing: 10) {
                        Button("Apply Baseline Date") {
                            Task { await state.setBaseline(to: customBaselineDate) }
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Set Baseline to Now") {
                            let now = Date()
                            customBaselineDate = now
                            Task { await state.resetBaselineToNow() }
                        }
                    }
                }

                if !state.config.monitoredGroups.isEmpty {
                    Section("WhatsApp Groups (\(enabledGroupCount) of \(state.config.monitoredGroups.count) selected)") {
                        HStack(spacing: 10) {
                            Text("Groups start unchecked. Check only the ones you want to track.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if enabledGroupCount > 0 {
                                Button("Uncheck All") {
                                    Task { await state.uncheckAllGroups() }
                                }
                                .font(.caption)
                            }
                        }

                        TextField("Search groups...", text: $groupSearchText)
                            .textFieldStyle(.roundedBorder)

                        ForEach(filteredGroups) { grp in
                            HStack {
                                Toggle(grp.name, isOn: Binding(
                                    get: { grp.isEnabled },
                                    set: { newValue in Task { await state.setGroupEnabled(id: grp.id, enabled: newValue) } }
                                ))
                                Picker("", selection: Binding(
                                    get: { grp.kind },
                                    set: { newKind in Task { await state.setGroupKind(id: grp.id, kind: newKind) } }
                                )) {
                                    Text("Official").tag(GroupKind.official)
                                    Text("Unofficial").tag(GroupKind.unofficial)
                                }
                                .frame(width: 120)
                            }
                        }
                    }
                }

                Section("AI Engine (Mac Local vs Gemini)") {
                    Picker("AI Provider", selection: $state.config.provider) {
                        ForEach(LLMProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    if state.config.provider == .appleLocal {
                        Text(state.isAppleLocalAvailable
                             ? "Apple On-Device Foundation Model is ready on your Mac (free, private, zero API keys)."
                             : "Apple Intelligence is unavailable; offline rule engine will be used automatically.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if state.config.provider != .localOnly {
                        SecureField("API Key", text: $state.config.apiKey)
                        TextField("Model", text: $state.config.model)
                    }
                    Button("Save Settings") {
                        Task { await state.saveConfig() }
                    }
                    .buttonStyle(.borderedProminent)
                }

                Section("Phone Website / PWA Sharing") {
                    Toggle("Run Glass Web Server (Port \(state.serverPort))", isOn: Binding(
                        get: { state.serverRunning },
                        set: { _ in state.toggleServer() }
                    ))
                    ForEach(state.localServerURLs, id: \.self) { url in
                        Text(url).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }

                Section("Manual .txt Import Fallback") {
                    HStack {
                        Button("Import Official .txt") { pickingGroup = .official }
                        Button("Import Unofficial .txt") { pickingGroup = .unofficial }
                    }
                    if !state.officialDraft.isEmpty || !state.unofficialDraft.isEmpty {
                        Button("Analyze Selected Files") {
                            Task { await state.analyzeDrafts() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    LabeledContent("Official Inbox Folder", value: state.inboxOfficialPath)
                    LabeledContent("Unofficial Inbox Folder", value: state.inboxUnofficialPath)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("WhatWeUpTo! Setup")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                        if state.whatsappStatus.isReady {
                            Task { await state.syncNow() }
                        }
                    }
                }
            }
        }
        .onAppear {
            customBaselineDate = state.report.trackingStartedAt
        }
        .onChange(of: state.report.trackingStartedAt) { _, newValue in
            customBaselineDate = newValue
        }
        .fileImporter(
            isPresented: Binding(get: { pickingGroup != nil }, set: { if !$0 { pickingGroup = nil } }),
            allowedContentTypes: [.plainText]
        ) { result in
            guard let group = pickingGroup, case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                if group == .official { state.officialDraft = text }
                else { state.unofficialDraft = text }
            }
            pickingGroup = nil
        }
    }
}

struct AmbientGlassBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.07, blue: 0.14),
                    Color(red: 0.08, green: 0.10, blue: 0.20),
                    Color(red: 0.04, green: 0.06, blue: 0.11)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.indigo.opacity(0.28))
                .frame(width: 440, height: 440)
                .blur(radius: 90)
                .offset(x: -220, y: -180)
            Circle()
                .fill(Color.cyan.opacity(0.20))
                .frame(width: 380, height: 380)
                .blur(radius: 90)
                .offset(x: 240, y: 140)
        }
        .ignoresSafeArea()
    }
}

struct ChipBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.2))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

extension View {
    @ViewBuilder
    func liquidGlassCard(cornerRadius: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, iOS 26.0, *) {
            self
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(.white.opacity(0.16), lineWidth: 1)
                )
        }
        #else
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(.white.opacity(0.16), lineWidth: 1)
            )
        #endif
    }

    @ViewBuilder
    func liquidGlassCapsule(highlighted: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, iOS 26.0, *) {
            if highlighted {
                self.glassEffect(.regular.tint(.indigo.opacity(0.55)).interactive(), in: .capsule)
            } else {
                self.glassEffect(.regular.interactive(), in: .capsule)
            }
        } else {
            self
                .background(highlighted ? Color.indigo.opacity(0.4) : Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
        }
        #else
        self
            .background(highlighted ? Color.indigo.opacity(0.4) : Color.white.opacity(0.08), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
        #endif
    }

    @ViewBuilder
    func glassPillButton(tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, iOS 26.0, *) {
            if let tint {
                self
                    .buttonStyle(.glassProminent)
                    .tint(tint)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            self.buttonStyle(.bordered)
        }
        #else
        self.buttonStyle(.bordered)
        #endif
    }
}
