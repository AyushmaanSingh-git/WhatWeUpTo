import SwiftUI
import UniformTypeIdentifiers
import WhatWeUptoCore

enum SidebarSection: String, CaseIterable, Identifiable {
    case official = "Official"
    case unofficial = "Unofficial"
    case seen = "Seen"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .official: return "tray.full"
        case .unofficial: return "bubble.left.and.bubble.right"
        case .seen: return "checkmark.circle"
        }
    }
}

enum KindFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case tasks = "Tasks"
    case update = "Updates"
    case material = "Materials"

    var id: String { rawValue }

    func matches(_ item: FeedItem) -> Bool {
        switch self {
        case .all: return true
        case .tasks: return item.kind == .deadline || item.kind == .todo
        case .update: return item.kind == .update
        case .material: return item.kind == .material
        }
    }
}

@main
struct WhatWeUptoMacApp: App {
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup("WhatWeUpTo!") {
            ContentView(state: state)
                .frame(minWidth: 780, minHeight: 560)
        }
        .windowStyle(.titleBar)
    }
}

struct ContentView: View {
    @Bindable var state: AppState
    @State private var selectedSection: SidebarSection = .official
    @State private var selectedKind: KindFilter = .all
    @State private var showSideMenu = true
    @State private var showSetupSheet = false
    @State private var confirmClearResync = false
    @State private var selectedItem: FeedItem?
    @State private var quickTodoTitle = ""

    private var sectionItems: [FeedItem] {
        switch selectedSection {
        case .official:
            return state.report.unreadFeedItems.filter { $0.groupKind == .official }
        case .unofficial:
            return state.report.unreadFeedItems.filter { $0.groupKind == .unofficial }
        case .seen:
            return state.report.readFeedItems
        }
    }

    private var visibleItems: [FeedItem] {
        guard selectedSection != .seen else {
            return sectionItems
        }
        return EventConsolidator.sortFeedItems(sectionItems.filter { selectedKind.matches($0) })
    }

    private var importantItems: [FeedItem] {
        visibleItems.filter(\.isImportantSection)
    }

    private var generalItems: [FeedItem] {
        visibleItems.filter { !$0.isImportantSection }
    }

    private var officialCount: Int {
        state.report.unreadFeedItems.filter { $0.groupKind == .official }.count
    }

    private var unofficialCount: Int {
        state.report.unreadFeedItems.filter { $0.groupKind == .unofficial }.count
    }

    private var seenCount: Int {
        state.report.readFeedItems.count
    }

    var body: some View {
        HStack(spacing: 0) {
            if showSideMenu {
                SideMenuView(
                    selectedSection: $selectedSection,
                    officialCount: officialCount,
                    unofficialCount: unofficialCount,
                    seenCount: seenCount,
                    state: state,
                    onSelectSection: { section in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedSection = section
                            selectedKind = .all
                        }
                    },
                    onOpenSettings: { showSetupSheet = true },
                    onClearAndResync: { confirmClearResync = true }
                )
                .frame(width: 216)
                .transition(.move(edge: .leading).combined(with: .opacity))

                Divider()
            }

            VStack(spacing: 0) {
                headerBar
                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if selectedSection != .seen {
                            quickAddBar
                        }

                        checklistContainer
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .sheet(isPresented: $showSetupSheet) {
            SetupSheetView(state: state)
                .frame(minWidth: 620, minHeight: 560)
        }
        .confirmationDialog(
            "Clear all items (including Seen) and re-sync?",
            isPresented: $confirmClearResync,
            titleVisibility: .visible
        ) {
            Button("Clear All & Re-sync", role: .destructive) {
                Task { await state.clearAllAndResync() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes all unread items, Seen items, and sync history, then immediately re-syncs from your current baseline date (\(state.report.trackingStartedAt.formatted(date: .abbreviated, time: .shortened))). Your selected groups, AI settings, and WhatsApp folder access stay intact.")
        }
        .sheet(item: $selectedItem) { item in
            MessageDetailSheet(
                item: item,
                isSeenView: selectedSection == .seen,
                onToggleRead: {
                    Task {
                        if selectedSection == .seen {
                            await state.markAsUnread(item.id)
                        } else {
                            await state.markAsRead(item.id)
                        }
                        selectedItem = nil
                    }
                }
            )
            .frame(minWidth: 500, idealWidth: 560, minHeight: 360)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    showSideMenu.toggle()
                }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showSideMenu ? "Hide menu" : "Show menu")

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(selectedSection.rawValue)
                    .font(.system(size: 19, weight: .semibold))
                Text("\(visibleItems.count)")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            if selectedSection != .seen {
                Picker("Filter", selection: $selectedKind) {
                    ForEach(KindFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 310)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var quickAddBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField("Add a reminder to \(selectedSection.rawValue.lowercased())...", text: $quickTodoTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .onSubmit { submitQuickTodo() }
            if !quickTodoTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add") { submitQuickTodo() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var checklistContainer: some View {
        if visibleItems.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: selectedSection == .seen ? "tray" : "checkmark.circle")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(emptyTitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(emptySubtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 72)
        } else if selectedSection == .seen {
            rowList(items: visibleItems)
        } else {
            VStack(alignment: .leading, spacing: 20) {
                if !importantItems.isEmpty {
                    prioritySection(title: "Important", accent: .red, items: importantItems)
                }
                if !generalItems.isEmpty {
                    prioritySection(title: "General", accent: .secondary, items: generalItems)
                }
            }
            .animation(.easeInOut(duration: 0.22), value: visibleItems.map(\.id))
        }
    }

    private func prioritySection(title: String, accent: Color, items: [FeedItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if accent == .red {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text("\(items.count)")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, 4)

            rowList(items: items)
        }
    }

    private func rowList(items: [FeedItem]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                ChecklistRow(
                    item: item,
                    isSeenView: selectedSection == .seen,
                    onOpenDetail: { selectedItem = item },
                    onToggleRead: {
                        Task {
                            if selectedSection == .seen {
                                await state.markAsUnread(item.id)
                            } else {
                                await state.markAsRead(item.id)
                            }
                        }
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))

                if idx < items.count - 1 {
                    Divider()
                        .padding(.leading, 44)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var emptyTitle: String {
        switch selectedSection {
        case .seen: return "Nothing read yet"
        case .official: return "All caught up in Official"
        case .unofficial: return "All caught up in Unofficial"
        }
    }

    private var emptySubtitle: String {
        if selectedSection == .seen {
            return "Messages you check off move here and can be restored anytime."
        }
        return "Unseen items stay here until you mark them as read. Use the menu to sync or adjust your baseline date."
    }

    private func submitQuickTodo() {
        let title = quickTodoTitle
        quickTodoTitle = ""
        let targetGroup: GroupKind = selectedSection == .unofficial ? .unofficial : .official
        Task { await state.addManualTodo(title: title, subject: "Personal", group: targetGroup) }
    }
}

struct SideMenuView: View {
    @Binding var selectedSection: SidebarSection
    let officialCount: Int
    let unofficialCount: Int
    let seenCount: Int
    @Bindable var state: AppState
    let onSelectSection: (SidebarSection) -> Void
    let onOpenSettings: () -> Void
    let onClearAndResync: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("WhatWeUpTo!")
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.top, 16)
                .padding(.bottom, 10)

            ForEach(SidebarSection.allCases) { section in
                let isSelected = selectedSection == section
                let count = countFor(section)
                Button {
                    onSelectSection(section)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: section.icon)
                            .font(.system(size: 13))
                            .frame(width: 18)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        Text(section.rawValue)
                            .font(.system(size: 13.5, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(.primary)
                        Spacer()
                        if count > 0 {
                            Text("\(count)")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        isSelected ? Color.primary.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider()
                .padding(.vertical, 10)

            sidebarActionButton(
                title: state.isSyncing ? "Syncing..." : "Sync",
                icon: "arrow.clockwise",
                accent: false,
                isDisabled: state.isSyncing
            ) {
                Task { await state.syncNow() }
            }

            sidebarActionButton(
                title: "Clear All & Re-sync",
                icon: "arrow.counterclockwise",
                accent: false,
                isDisabled: state.isSyncing,
                action: onClearAndResync
            )

            sidebarActionButton(
                title: state.serverRunning ? "Phone Web Live" : "Phone Web",
                icon: state.serverRunning ? "dot.radiowaves.left.and.right" : "iphone",
                accent: state.serverRunning,
                isDisabled: false
            ) {
                state.toggleServer()
            }

            sidebarActionButton(
                title: "Settings",
                icon: "gearshape",
                accent: false,
                isDisabled: false,
                action: onOpenSettings
            )

            Spacer()

            VStack(alignment: .leading, spacing: 3) {
                Text("Since \(state.report.trackingStartedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                if !state.report.stats.providerUsed.isEmpty {
                    Text(state.report.stats.providerUsed)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Text(state.statusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func sidebarActionButton(
        title: String,
        icon: String,
        accent: Bool,
        isDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .frame(width: 18)
                    .foregroundStyle(accent ? Color.green : Color.secondary)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(accent ? Color.green : Color.primary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }

    private func countFor(_ section: SidebarSection) -> Int {
        switch section {
        case .official: return officialCount
        case .unofficial: return unofficialCount
        case .seen: return seenCount
        }
    }
}

struct ChecklistRow: View {
    let item: FeedItem
    let isSeenView: Bool
    let onOpenDetail: () -> Void
    let onToggleRead: () -> Void
    @State private var isHovering = false

    private var cleanPreview: String? {
        let trimmed = item.details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let due = item.dueText?.trimmingCharacters(in: .whitespacesAndNewlines), !due.isEmpty {
            let low = trimmed.lowercased()
            if low == "deadline: \(due.lowercased())" || low == "due: \(due.lowercased())" || low == due.lowercased() {
                return nil
            }
        }
        if trimmed.caseInsensitiveCompare(item.title) == .orderedSame {
            return nil
        }
        return trimmed
    }

    private var showSubject: Bool {
        let s = item.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return !s.isEmpty && s.caseInsensitiveCompare("General") != .orderedSame && s.count <= 24
    }

    private var isPDF: Bool {
        (item.urlOrAttachment?.lowercased().hasSuffix(".pdf") == true) ||
        (item.fullMessage?.contains("[PDF Notice:") == true)
    }

    private var kindDisplayLabel: String {
        switch item.kind {
        case .deadline, .todo: return "Task"
        case .update: return "Update"
        case .material: return "Material"
        }
    }

    private var followUpCount: Int {
        item.reminderCount ?? item.relatedMessages?.count ?? 0
    }

    private var previousDueText: String? {
        item.dateHistory?.first?.previousDueText
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggleRead) {
                Image(systemName: isSeenView ? "checkmark.circle.fill" : (isHovering ? "checkmark.circle" : "circle"))
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(isSeenView ? Color.secondary : (isHovering ? Color.accentColor : Color.secondary.opacity(0.65)))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 1)
            .help(isSeenView ? "Restore to unread" : "Mark as read")

            Button(action: onOpenDetail) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(isSeenView ? .secondary : .primary)
                            .strikethrough(isSeenView)
                            .multilineTextAlignment(.leading)

                        if let preview = cleanPreview {
                            Text(preview)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }

                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(dotColor(for: item))
                                    .frame(width: 6, height: 6)
                                Text(kindDisplayLabel)
                            }

                            if followUpCount > 0 {
                                Text("·")
                                Text(followUpCount == 1 ? "Reminder" : "Reminder · \(followUpCount + 1) msgs")
                                    .foregroundStyle(.secondary)
                            }

                            if showSubject {
                                Text("·")
                                Text(item.subject)
                            }

                            if isPDF {
                                Text("·")
                                Label("PDF", systemImage: "doc.text")
                            }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 12)

                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .trailing, spacing: 2) {
                            if let due = item.dueText, !due.isEmpty {
                                Text(due)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                if let prevDue = previousDueText, !prevDue.isEmpty {
                                    Text("was \(prevDue)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.tertiary)
                                        .strikethrough()
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            } else {
                                Text(item.timestamp.formatted(date: .abbreviated, time: .omitted))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .opacity(isHovering ? 1 : 0)
                            .padding(.top, 2)
                    }
                    .padding(.top, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isHovering ? Color.primary.opacity(0.03) : Color.clear)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
    }

    private func dotColor(for item: FeedItem) -> Color {
        if item.isImportantSection { return .orange }
        switch item.kind {
        case .deadline, .todo: return .blue
        case .update: return .secondary
        case .material: return .teal
        }
    }
}

struct MessageDetailSheet: View {
    let item: FeedItem
    let isSeenView: Bool
    let onToggleRead: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var bodyText: String {
        if let full = item.fullMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !full.isEmpty {
            return full
        }
        if !item.details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return item.details
        }
        return item.title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(item.kind == .deadline || item.kind == .todo ? "Task" : item.kind.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("·  \(item.isImportantSection ? "Important" : "General")")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(item.isImportantSection ? Color.orange : Color.secondary)
                        if let count = item.reminderCount, count > 0 {
                            Text("·  Reminder")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        if let due = item.dueText, !due.isEmpty {
                            Text("·  Due \(due)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.orange)
                        }
                    }
                    Text(item.title)
                        .font(.system(size: 18, weight: .semibold))
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let due = item.dueText, !due.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Due \(due)")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.orange)
                            if let basis = item.dueBasis, !basis.isEmpty {
                                Text(basis)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        Label(item.sender, systemImage: "person")
                        Label(item.groupName, systemImage: "bubble.left")
                        Label("Sent \(item.timestamp.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 6) {
                        Text((item.reminderCount ?? 0) > 0 ? "Latest Message (Reminder)" : "Full Message")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .textCase(.uppercase)

                        Text(bodyText)
                            .font(.system(size: 13.5))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                            )
                    }

                    if let changes = item.dateHistory, !changes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Date Change History")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .textCase(.uppercase)

                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(changes) { entry in
                                    HStack(spacing: 8) {
                                        Text(entry.reason)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(.orange)
                                        Text("\(entry.previousDueText) → \(entry.newDueText)")
                                            .font(.system(size: 12.5))
                                        Spacer()
                                        Text(entry.changedAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 11))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            .padding(12)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                            )
                        }
                    }

                    if let related = item.relatedMessages, !related.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Earlier Messages (\(related.count))")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .textCase(.uppercase)

                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(related) { msg in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Text(msg.sender)
                                                .font(.system(size: 11.5, weight: .medium))
                                            Text("·  \(msg.timestamp.formatted(date: .abbreviated, time: .shortened))")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.tertiary)
                                        }
                                        Text(msg.text)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                                    )
                                }
                            }
                        }
                    }

                    if let link = item.urlOrAttachment, !link.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Link / Attachment")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .textCase(.uppercase)

                            if let url = URL(string: link), link.hasPrefix("http") {
                                Link(link, destination: url)
                                    .font(.system(size: 13))
                            } else {
                                Label(link, systemImage: link.lowercased().hasSuffix(".pdf") ? "doc.text" : "paperclip")
                                    .font(.system(size: 13))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .padding(20)
            }

            Divider()

            HStack {
                Spacer()
                Button(isSeenView ? "Restore to Unread" : "Mark as Read") {
                    onToggleRead()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct SetupSheetView: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var pickingGroup: GroupKind?
    @State private var groupSearchText = ""
    @State private var customBaselineDate = Date()
    @State private var confirmClearData = false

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
                Section("WhatsApp Connection (Folder-Only Access)") {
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

                Section("AI Engine (Mac Local vs Cloud)") {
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
                    Toggle("Run Web Server (Port \(state.serverPort))", isOn: Binding(
                        get: { state.serverRunning },
                        set: { _ in state.toggleServer() }
                    ))
                    ForEach(state.localServerURLs, id: \.self) { url in
                        Text(url).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }

                Section("Manual Import (.txt or .pdf Notices)") {
                    Text("WhatsApp PDF notices in your authorized folder are scanned automatically using PDFKit (+ Vision OCR for scanned PDFs). You can also import a .txt chat export or .pdf notice below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Import Official .txt / .pdf") { pickingGroup = .official }
                        Button("Import Unofficial .txt / .pdf") { pickingGroup = .unofficial }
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

                Section("Data Management") {
                    Text("Removes all unread items, Seen items, and sync history, then immediately re-syncs from your current baseline date so old checkboxes don't repeat after updates. Selected groups, AI settings, and WhatsApp folder access are kept.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Clear All & Re-sync…", role: .destructive) {
                        confirmClearData = true
                    }
                    .disabled(state.isSyncing)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .confirmationDialog(
                "Clear all items (including Seen) and re-sync?",
                isPresented: $confirmClearData,
                titleVisibility: .visible
            ) {
                Button("Clear All & Re-sync", role: .destructive) {
                    Task {
                        dismiss()
                        await state.clearAllAndResync()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Clears unread, Seen, and sync history, then re-syncs fresh from \(state.report.trackingStartedAt.formatted(date: .abbreviated, time: .shortened)). Your groups, AI settings, and folder permission stay intact.")
            }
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
            allowedContentTypes: [.plainText, .pdf]
        ) { result in
            guard let group = pickingGroup, case .success(let url) = result else { return }
            pickingGroup = nil
            Task { await state.importNoticeFile(url: url, group: group) }
        }
    }
}
