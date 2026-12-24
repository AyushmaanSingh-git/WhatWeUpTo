import Foundation
import SQLite3

public enum WhatsAppContainerStatus: Sendable, Equatable {
    case ready(databasePath: String)
    case needsFolderAccess(suggestedDirectory: String)
    case notFound(expectedPath: String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var summaryText: String {
        switch self {
        case .ready(let path):
            return "Connected (folder-only access): \(path)"
        case .needsFolderAccess:
            return "Grant access to only the WhatsApp folder (no Full Disk Access needed)."
        case .notFound:
            return "Select the WhatsApp data folder containing ChatStorage.sqlite, or use .txt import."
        }
    }
}

public struct WhatsAppDesktopReader: Sendable {
    public init() {}

    public static var defaultContainerFolderURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared", isDirectory: true)
    }

    public static var defaultDatabaseURL: URL {
        defaultContainerFolderURL.appendingPathComponent("ChatStorage.sqlite")
    }

    public static func databaseURL(forFolderOrFile url: URL) -> URL {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return url.appendingPathComponent("ChatStorage.sqlite")
        }
        if url.lastPathComponent.lowercased().hasSuffix(".sqlite") {
            return url
        }
        return url.appendingPathComponent("ChatStorage.sqlite")
    }

    public func checkStatus(folderURL: URL? = nil) -> WhatsAppContainerStatus {
        let targetFolder = folderURL ?? WhatsAppDesktopReader.defaultContainerFolderURL
        let dbURL = WhatsAppDesktopReader.databaseURL(forFolderOrFile: targetFolder)
        let path = dbURL.path

        if FileManager.default.isReadableFile(atPath: path) {
            return .ready(databasePath: path)
        }

        if folderURL == nil {
            return .needsFolderAccess(suggestedDirectory: targetFolder.path)
        }

        var st = stat()
        if stat(path, &st) != 0 && (errno == EPERM || errno == EACCES) {
            return .needsFolderAccess(suggestedDirectory: targetFolder.path)
        }
        return .notFound(expectedPath: path)
    }

    public func listGroupChats(folderURL: URL? = nil) -> [MonitoredGroup] {
        let dbURL = WhatsAppDesktopReader.databaseURL(forFolderOrFile: folderURL ?? WhatsAppDesktopReader.defaultContainerFolderURL)
        guard let db = openReadOnlyDatabase(at: dbURL) else { return [] }
        defer { sqlite3_close(db) }

        let sql = """
        SELECT ZCONTACTJID, ZPARTNERNAME, ZLASTMESSAGEDATE
        FROM ZWACHATSESSION
        WHERE (ZCONTACTJID LIKE '%@g.us' OR ZSESSIONTYPE = 1)
          AND ZPARTNERNAME IS NOT NULL
        ORDER BY ZLASTMESSAGEDATE DESC
        LIMIT 200;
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
            groups.append(MonitoredGroup(id: jid, name: name, kind: inferredKind, isEnabled: false, lastSyncedAt: lastDate))
        }
        return groups
    }

    /// Reads ONLY messages newer than `sinceDate` ("start from now, not old data")
    /// from the configured monitored groups inside the user-authorized folder.
    public func fetchMessages(
        since sinceDate: Date,
        monitoredGroups: [MonitoredGroup],
        folderURL: URL? = nil
    ) -> [ChatMessage] {
        let enabled = monitoredGroups.filter(\.isEnabled)
        let dbURL = WhatsAppDesktopReader.databaseURL(forFolderOrFile: folderURL ?? WhatsAppDesktopReader.defaultContainerFolderURL)
        guard !enabled.isEmpty, let db = openReadOnlyDatabase(at: dbURL) else {
            return []
        }
        defer { sqlite3_close(db) }

        let groupLookup = Dictionary(uniqueKeysWithValues: enabled.map { ($0.id, $0) })
        let sinceRef = sinceDate.timeIntervalSinceReferenceDate
        let placeholders = Array(repeating: "?", count: enabled.count).joined(separator: ", ")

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
        WHERE s.ZCONTACTJID IN (\(placeholders))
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

        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, grp) in enabled.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), grp.id, -1, sqliteTransient)
        }
        sqlite3_bind_double(stmt, Int32(enabled.count + 1), sinceRef)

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
