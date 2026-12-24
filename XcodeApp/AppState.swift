import Foundation
import Observation
import WhatWeUptoCore
import WhatWeUptoServer

#if canImport(AppKit)
import AppKit
#endif

@MainActor
@Observable
final class AppState {
    var report = AnalysisReport()
    var config = LLMConfig()
    var whatsappStatus: WhatsAppContainerStatus = .needsFolderAccess(suggestedDirectory: WhatsAppDesktopReader.defaultContainerFolderURL.path)
    var grantedFolderPath: String?
    var officialDraft = ""
    var unofficialDraft = ""
    var isSyncing = false
    var serverRunning = false
    var serverPort: UInt16 = 8080
    var statusMessage = "Tracking from now"
    var localServerURLs: [String] = []

    private let store = WorkspaceStore()
    private var server: WhatWeUptoHTTPServer?
    private var syncTimerTask: Task<Void, Never>?
    private var grantedFolderURL: URL?
    private var isAccessingGrantedFolder = false
    private let bookmarkDefaultsKey = "whatweupto.whatsappFolderBookmark"

    init() {
        restoreSavedFolderBookmark()
        Task {
            await refresh()
            startAutoSyncLoop()
        }
    }

    var inboxOfficialPath: String { store.officialInboxURL.path }
    var inboxUnofficialPath: String { store.unofficialInboxURL.path }
    var isAppleLocalAvailable: Bool { LLMExtractor.isAppleLocalAvailable }

    func refresh() async {
        whatsappStatus = await store.whatsappContainerStatus(folderURL: grantedFolderURL)
        _ = await store.scanInboxIfNeeded()
        if whatsappStatus.isReady {
            _ = await store.refreshWhatsAppGroups(folderURL: grantedFolderURL)
        }
        report = await store.currentReport()
        config = await store.currentConfig()
    }

    func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        whatsappStatus = await store.whatsappContainerStatus(folderURL: grantedFolderURL)
        let inboxHit = await store.scanInboxIfNeeded()
        let desktopHit = await store.syncFromWhatsAppDesktop(folderURL: grantedFolderURL)
        report = await store.currentReport()
        config = await store.currentConfig()

        if desktopHit || inboxHit {
            statusMessage = "Synced new updates • \(report.unreadFeedItems.count) unread"
        } else {
            statusMessage = "Up to date • \(report.unreadFeedItems.count) unread"
        }
    }

    func loadDemo() async {
        isSyncing = true
        defer { isSyncing = false }
        report = await store.loadDemo()
        statusMessage = "Demo loaded • \(report.stats.noiseReductionPercent)% BS filtered"
    }

    func setBaseline(to date: Date) async {
        report = await store.setBaseline(to: date, clearExistingItems: false)
        if whatsappStatus.isReady {
            await syncNow()
        } else {
            statusMessage = "Baseline set to \(date.formatted(date: .abbreviated, time: .shortened))"
        }
    }

    func resetBaselineToNow() async {
        report = await store.resetBaselineToNow(clearExistingItems: false)
        statusMessage = "Baseline set to now (old messages ignored)"
    }

    func clearChecklistData() async {
        report = await store.clearAll(preserveBaseline: true)
        statusMessage = "Checklist & seen cleared • Baseline kept"
    }

    func clearAllAndResync() async {
        guard !isSyncing else { return }
        report = await store.clearAll(preserveBaseline: true)
        statusMessage = "Cleared all & seen • Re-syncing..."
        await syncNow()
    }

    func markAsRead(_ id: String) async {
        report = await store.markFeedItemRead(id: id)
        statusMessage = "\(report.unreadFeedItems.count) unread remaining"
    }

    func markAsUnread(_ id: String) async {
        report = await store.markFeedItemUnread(id: id)
        statusMessage = "\(report.unreadFeedItems.count) unread remaining"
    }

    func addManualTodo(title: String, subject: String, group: GroupKind = .official) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        report = await store.addManualTodo(title: trimmed, subject: subject, priority: .medium, group: group)
        statusMessage = "Added to checklist"
    }

    func analyzeDrafts() async {
        isSyncing = true
        defer { isSyncing = false }
        await store.updateConfig(config)
        report = await store.ingest(
            officialText: officialDraft,
            unofficialText: unofficialDraft,
            replaceExisting: false
        )
        officialDraft = ""
        unofficialDraft = ""
        statusMessage = "Added • \(report.stats.noiseReductionPercent)% noise removed"
    }

    func importNoticeFile(url: URL, group: GroupKind) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        if url.pathExtension.lowercased() == "pdf" {
            isSyncing = true
            defer { isSyncing = false }
            let ok = await store.ingestPDF(url: url, group: group)
            report = await store.currentReport()
            statusMessage = ok ? "Scanned PDF notice: \(url.lastPathComponent)" : "No readable text found in PDF"
        } else if let text = try? String(contentsOf: url, encoding: .utf8) {
            if group == .official { officialDraft = text }
            else { unofficialDraft = text }
            statusMessage = "Loaded \(url.lastPathComponent)"
        }
    }

    func saveConfig() async {
        await store.updateConfig(config)
        statusMessage = "Saved (\(config.provider.displayName))"
    }

    func setGroupEnabled(id: String, enabled: Bool) async {
        if let idx = config.monitoredGroups.firstIndex(where: { $0.id == id }) {
            config.monitoredGroups[idx].isEnabled = enabled
            await store.updateConfig(config)
        }
    }

    func uncheckAllGroups() async {
        config.monitoredGroups = await store.setAllGroupsEnabled(false)
        statusMessage = "All groups unchecked"
    }

    func setGroupKind(id: String, kind: GroupKind) async {
        if let idx = config.monitoredGroups.firstIndex(where: { $0.id == id }) {
            config.monitoredGroups[idx].kind = kind
            await store.updateConfig(config)
        }
    }

    /// Prompts the user to grant read-only access ONLY to the specific WhatsApp data folder
    /// via macOS Security-Scoped Bookmarks (no Full Disk Access required).
    func chooseWhatsAppFolder() {
        #if canImport(AppKit)
        let panel = NSOpenPanel()
        panel.title = "Select WhatsApp Folder"
        panel.message = "Grant read-only access only to the WhatsApp folder (no Full Disk Access needed)."
        panel.prompt = "Grant Folder Access"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = realHomeDirectory()
            .appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared", isDirectory: true)

        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        saveFolderBookmark(for: selectedURL)
        Task { await refresh() }
        #endif
    }

    func revokeWhatsAppFolder() {
        if isAccessingGrantedFolder, let grantedFolderURL {
            grantedFolderURL.stopAccessingSecurityScopedResource()
        }
        isAccessingGrantedFolder = false
        grantedFolderURL = nil
        grantedFolderPath = nil
        UserDefaults.standard.removeObject(forKey: bookmarkDefaultsKey)
        statusMessage = "Folder access revoked"
        Task { await refresh() }
    }

    func toggleServer() {
        if serverRunning {
            server?.stop()
            server = nil
            serverRunning = false
            localServerURLs = []
            statusMessage = "Phone/Web server stopped"
        } else {
            let newServer = WhatWeUptoHTTPServer(store: store, host: "0.0.0.0", port: serverPort)
            do {
                try newServer.start()
                server = newServer
                serverRunning = true
                localServerURLs = ["http://localhost:\(serverPort)"] + discoverLANIPs().map { "http://\($0):\(serverPort)" }
                statusMessage = "Phone/Web Glass UI live on port \(serverPort)"
            } catch {
                statusMessage = "Server error: \(error.localizedDescription)"
            }
        }
    }

    private func saveFolderBookmark(for url: URL) {
        if isAccessingGrantedFolder, let oldURL = grantedFolderURL {
            oldURL.stopAccessingSecurityScopedResource()
            isAccessingGrantedFolder = false
        }

        if let data = try? url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(data, forKey: bookmarkDefaultsKey)
        }

        isAccessingGrantedFolder = url.startAccessingSecurityScopedResource()
        grantedFolderURL = url
        grantedFolderPath = url.path
        statusMessage = "Authorized folder: \(url.lastPathComponent)"
    }

    private func restoreSavedFolderBookmark() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkDefaultsKey) else { return }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else { return }

        if isStale {
            saveFolderBookmark(for: url)
        } else {
            isAccessingGrantedFolder = url.startAccessingSecurityScopedResource()
            grantedFolderURL = url
            grantedFolderPath = url.path
        }
    }

    private func realHomeDirectory() -> URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private func startAutoSyncLoop() {
        syncTimerTask?.cancel()
        syncTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = max(15, self?.config.syncIntervalSeconds ?? 30)
                try? await Task.sleep(for: .seconds(interval))
                guard let self, self.config.autoSyncEnabled else { continue }
                await self.syncNow()
            }
        }
    }

    private func discoverLANIPs() -> [String] {
        var ips: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let iface = ptr?.pointee {
            if iface.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: iface.ifa_name)
                if name != "lo0" {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(iface.ifa_addr, socklen_t(iface.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    let ip = host.withUnsafeBufferPointer { buf in
                        String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    }
                    if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                        ips.append(ip)
                    }
                }
            }
            ptr = iface.ifa_next
        }
        return Array(Set(ips)).sorted()
    }
}
