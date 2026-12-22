import Foundation
import SQLite3

public enum WhatsAppContainerStatus: Sendable, Equatable {
    case ready(databasePath: String)
    case needsFullDiskAccess(expectedPath: String)
    case notFound(expectedPath: String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var summaryText: String {
        switch self {
        case .ready(let path):
            return "Connected to WhatsApp Desktop (\(path))"
        case .needsFullDiskAccess:
            return "Grant Full Disk Access to WhatWeUpTo! in System Settings -> Privacy & Security to auto-read WhatsApp groups."
        case .notFound:
            return "WhatsApp Desktop database not found yet. Open WhatsApp Desktop on Mac or use the Inbox folder / .txt import."
        }
    }
}

public struct WhatsAppDesktopReader: Sendable {
    public init() {}

    public static var defaultDatabaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite")
    }

    public func checkStatus(databaseURL: URL = WhatsAppDesktopReader.defaultDatabaseURL) -> WhatsAppContainerStatus {
        let path = databaseURL.path
        let containerDir = databaseURL.deletingLastPathComponent().path

        if FileManager.default.isReadableFile(atPath: path) {
            return .ready(databasePath: path)
        }

        // Check if container directory exists (even if unreadable without Full Disk Access)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: containerDir, isDirectory: &isDir) {
            return .needsFullDiskAccess(expectedPath: path)
        }

        // Probe errno with stat() to distinguish EPERM vs ENOENT
        var st = stat()
        if stat(path, &st) != 0 && (errno == EPERM || errno == EACCES) {
            return .needsFullDiskAccess(expectedPath: path)
        }
        return .notFound(expectedPath: path)
    }

    public func listGroupChats(databaseURL: URL = WhatsAppDesktopReader.defaultDatabaseURL) -> [MonitoredGroup] {
        guard let db = openReadOnlyDatabase(at: databaseURL) else { return [] }
        defer { sqlite3_close(db) }

        let sql = """
        SELECT ZCONTACTJID, ZPARTNERNAME, ZLASTMESSAGEDATE
        FROM ZWACHATSESSION
        WHERE (ZCONTACTJID LIKE '%@g.us' OR ZSESSIONTYPE = 1)
          AND ZPARTNERNAME IS NOT NULL
        ORDER BY ZLASTMESSAGEDATE DESC
        LIMIT 100;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var groups: [MonitoredGroup] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let jidC = sqlite3_column_text(stmt, 0),
                  let nameC = sqlite3_column_text(stmt, 1) else { continue }
            let jid = String(cString: jidC)
            let name = String(cString: nameC)
            let lastTs = sqlite3_column_double(stmt, 2)
            let lastDate = lastTs > 0 ? Date(timeIntervalSinceReferenceDate: lastTs) : nil
            let inferredKind: GroupKind = inferGroupKind(from: name)
            groups.append(MonitoredGroup(id: jid, name: name, kind: inferredKind, isEnabled: true, lastSyncedAt: lastDate))
        }
        return groups
    }

    /// Reads ONLY messages newer than `sinceDate` ("start from now, not old data")
    /// from the configured monitored groups.
    public func fetchMessages(
        since sinceDate: Date,
        monitoredGroups: [MonitoredGroup],
        databaseURL: URL = WhatsAppDesktopReader.defaultDatabaseURL
    ) -> [ChatMessage] {
        let enabled = monitoredGroups.filter(\.isEnabled)
        guard !enabled.isEmpty, let db = openReadOnlyDatabase(at: databaseURL) else {
            return []
        }
        defer { sqlite3_close(db) }

        let groupLookup = Dictionary(uniqueKeysWithValues: enabled.map { ($0.id, $0) })
        let sinceRef = sinceDate.timeIntervalSinceReferenceDate

        let sql = """
        SELECT
            s.ZCONTACTJID,
            s.ZPARTNERNAME,
            m.ZTEXT,
            m.ZMESSAGEDATE,
            COALESCE(m.ZPUSHNAME, m.ZFROMJID, 'Member') AS SENDER,
            m.ZISFROMME
        FROM ZWAMESSAGE m
        JOIN ZWACHATSESSION s ON m.ZCHATSESSION = s.Z_PK
        WHERE (s.ZCONTACTJID LIKE '%@g.us' OR s.ZSESSIONTYPE = 1)
          AND m.ZMESSAGEDATE > ?
          AND m.ZTEXT IS NOT NULL
        ORDER BY m.ZMESSAGEDATE ASC
        LIMIT 1000;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_double(stmt, 1, sinceRef)

        let parser = WhatsAppParser()
        let formatter = ISO8601DateFormatter()
        var results: [ChatMessage] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let jidC = sqlite3_column_text(stmt, 0),
                  let textC = sqlite3_column_text(stmt, 2) else { continue }
            let jid = String(cString: jidC)
            guard let groupConfig = groupLookup[jid] else { continue }

            let text = String(cString: textC).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let tsDouble = sqlite3_column_double(stmt, 3)
            let msgDate = Date(timeIntervalSinceReferenceDate: tsDouble)
            let isFromMe = sqlite3_column_int(stmt, 5) == 1
            let rawSender = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "Member"
            let sender = isFromMe ? "You" : cleanSender(rawSender)

            let rawTS = formatter.string(from: msgDate)
            let urls = parser.extractURLs(from: text)
            let attachments = parser.extractAttachments(from: text)
            let id = parser.stableHash("\(jid)|\(rawTS)|\(sender)|\(text)")

            results.append(ChatMessage(
                id: id,
                timestamp: msgDate,
                rawTimestamp: rawTS,
                sender: sender,
                text: text,
                group: groupConfig.kind,
                groupName: groupConfig.name,
                isSystemMessage: false,
                urls: urls,
                attachments: attachments
            ))
        }

        return results
    }

    private func openReadOnlyDatabase(at url: URL) -> OpaquePointer? {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        if sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK {
            return db
        }
        if let db { sqlite3_close(db) }
        return nil
    }

    private func inferGroupKind(from name: String) -> GroupKind {
        let lower = name.lowercased()
        let officialHints = ["official", "notice", "announcement", "dept", "department", "faculty", "cr ", "batch", "placement"]
        if officialHints.contains(where: { lower.contains($0) }) {
            return .official
        }
        return .unofficial
    }

    private func cleanSender(_ raw: String) -> String {
        if let atIdx = raw.firstIndex(of: "@") {
            return String(raw[..<atIdx])
        }
        return raw
    }
}
