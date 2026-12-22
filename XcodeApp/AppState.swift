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
    var whatsappStatus: WhatsAppContainerStatus = .notFound(expectedPath: WhatsAppDesktopReader.defaultDatabaseURL.path)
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

    init() {
        Task {
            await refresh()
            startAutoSyncLoop()
        }
    }

    var inboxOfficialPath: String { store.officialInboxURL.path }
    var inboxUnofficialPath: String { store.unofficialInboxURL.path }
    var isAppleLocalAvailable: Bool { LLMExtractor.isAppleLocalAvailable }

    func refresh() async {
        whatsappStatus = await store.whatsappContainerStatus()
        _ = await store.scanInboxIfNeeded()
        if whatsappStatus.isReady {
            _ = await store.refreshWhatsAppGroups()
        }
        report = await store.currentReport()
        config = await store.currentConfig()
    }

    func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        whatsappStatus = await store.whatsappContainerStatus()
        let inboxHit = await store.scanInboxIfNeeded()
        let desktopHit = await store.syncFromWhatsAppDesktop()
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

    func resetBaselineToNow() async {
        report = await store.resetBaselineToNow(clearExistingItems: false)
        statusMessage = "Baseline set to now (old messages ignored)"
    }

    func markAsRead(_ id: String) async {
        report = await store.markFeedItemRead(id: id)
        statusMessage = "\(report.unreadFeedItems.count) unread remaining"
    }

    func markAsUnread(_ id: String) async {
        report = await store.markFeedItemUnread(id: id)
        statusMessage = "\(report.unreadFeedItems.count) unread remaining"
    }

    func addManualTodo(title: String, subject: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        report = await store.addManualTodo(title: trimmed, subject: subject, priority: .medium)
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
        statusMessage = "Added • \(report.stats.noiseReductionPercent)% BS removed"
    }

    func saveConfig() async {
        await store.updateConfig(config)
        statusMessage = "Saved (\(config.provider.displayName))"
    }

    func toggleGroupEnabled(id: String) async {
        if let idx = config.monitoredGroups.firstIndex(where: { $0.id == id }) {
            config.monitoredGroups[idx].isEnabled.toggle()
            await store.updateConfig(config)
        }
    }

    func setGroupKind(id: String, kind: GroupKind) async {
        if let idx = config.monitoredGroups.firstIndex(where: { $0.id == id }) {
            config.monitoredGroups[idx].kind = kind
            await store.updateConfig(config)
        }
    }

    func openFullDiskAccessSettings() {
        #if canImport(AppKit)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
        #endif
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
