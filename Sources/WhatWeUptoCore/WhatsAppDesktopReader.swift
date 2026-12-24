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

        let baseFolder = dbURL.deletingLastPathComponent()
        let senderDirectory = loadSenderDirectory(chatDB: db, baseFolder: baseFolder)

        let msgCols = tableColumns(db, table: "ZWAMESSAGE")
        let mediaCols = tableColumns(db, table: "ZWAMEDIAITEM")
        let groupMemberCols = tableColumns(db, table: "ZWAGROUPMEMBER")

        let hasMediaJoin = msgCols.contains("ZMEDIAITEM") && mediaCols.contains("ZMEDIALOCALPATH")
        let hasMediaTitle = mediaCols.contains("ZTITLE")
        let hasMemberJoin = msgCols.contains("ZGROUPMEMBER") && groupMemberCols.contains("Z_PK")

        let mediaSelect = hasMediaJoin
            ? "mi.ZMEDIALOCALPATH, \(hasMediaTitle ? "mi.ZTITLE" : "NULL")"
            : "NULL, NULL"
        let mediaJoin = hasMediaJoin
            ? "LEFT JOIN ZWAMEDIAITEM mi ON m.ZMEDIAITEM = mi.Z_PK"
            : ""
        let contentFilter = hasMediaJoin
            ? "(m.ZTEXT IS NOT NULL OR mi.ZMEDIALOCALPATH LIKE '%.pdf')"
            : "m.ZTEXT IS NOT NULL"

        let msgPushExpr = msgCols.contains("ZPUSHNAME") ? "m.ZPUSHNAME" : "NULL"
        let msgFromExpr = msgCols.contains("ZFROMJID") ? "m.ZFROMJID" : "NULL"
        let gmJIDExpr = (hasMemberJoin && groupMemberCols.contains("ZMEMBERJID")) ? "gm.ZMEMBERJID" : "NULL"
        let gmContactExpr = (hasMemberJoin && groupMemberCols.contains("ZCONTACTNAME")) ? "gm.ZCONTACTNAME" : "NULL"
        let gmFirstExpr = (hasMemberJoin && groupMemberCols.contains("ZFIRSTNAME")) ? "gm.ZFIRSTNAME" : "NULL"
        let gmPushExpr = (hasMemberJoin && groupMemberCols.contains("ZPUSHNAME")) ? "gm.ZPUSHNAME" : "NULL"
        let memberJoin = hasMemberJoin
            ? "LEFT JOIN ZWAGROUPMEMBER gm ON m.ZGROUPMEMBER = gm.Z_PK"
            : ""

        let groupLookup = Dictionary(uniqueKeysWithValues: enabled.map { ($0.id, $0) })
        let sinceRef = sinceDate.timeIntervalSinceReferenceDate
        let placeholders = Array(repeating: "?", count: enabled.count).joined(separator: ", ")

        let sql = """
        SELECT
            s.ZCONTACTJID,
            s.ZPARTNERNAME,
            COALESCE(m.ZTEXT, ''),
            m.ZMESSAGEDATE,
            \(msgPushExpr),
            m.ZISFROMME,
            \(mediaSelect),
            \(msgFromExpr),
            \(gmJIDExpr),
            \(gmContactExpr),
            \(gmFirstExpr),
            \(gmPushExpr)
        FROM ZWAMESSAGE m
        JOIN ZWACHATSESSION s ON m.ZCHATSESSION = s.Z_PK
        \(mediaJoin)
        \(memberJoin)
        WHERE s.ZCONTACTJID IN (\(placeholders))
          AND m.ZMESSAGEDATE > ?
          AND \(contentFilter)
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
        let pdfScanner = PDFNoticeScanner()
        let formatter = ISO8601DateFormatter()
        var results: [ChatMessage] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let jidC = sqlite3_column_text(stmt, 0) else { continue }
            let jid = String(cString: jidC)
            guard let groupConfig = groupLookup[jid] else { continue }

            let rawText = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            var attachments = parser.extractAttachments(from: text)

            if let localPathC = sqlite3_column_text(stmt, 6) {
                let localPath = String(cString: localPathC)
                if localPath.lowercased().hasSuffix(".pdf") {
                    let mediaTitle = sqlite3_column_text(stmt, 7).map { String(cString: $0) } ?? ""
                    let fileName = mediaTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? URL(fileURLWithPath: localPath).lastPathComponent
                        : mediaTitle.trimmingCharacters(in: .whitespacesAndNewlines)

                    if let pdfURL = resolvePDFURL(localPath: localPath, baseFolder: baseFolder) {
                        attachments.append(fileName)
                        switch pdfScanner.inspect(url: pdfURL, displayName: fileName) {
                        case .notice(let extracted):
                            let pdfBlock = "[PDF Notice: \(fileName)]\n\(extracted)"
                            text = text.isEmpty ? pdfBlock : "\(text)\n\n\(pdfBlock)"
                        case .nonNotice(_, let summary):
                            text = text.isEmpty ? summary : "\(text)\n\n\(summary)"
                        }
                    } else if text.isEmpty {
                        attachments.append(fileName)
                        text = "Check \(fileName) in WhatsApp for full details."
                    }
                }
            }

            guard !text.isEmpty else { continue }

            let tsDouble = sqlite3_column_double(stmt, 3)
            let msgDate = Date(timeIntervalSinceReferenceDate: tsDouble)
            let isFromMe = sqlite3_column_int(stmt, 5) == 1
            let msgPushName = sqlite3_column_text(stmt, 4).map { String(cString: $0) }
            let msgFromJID = sqlite3_column_text(stmt, 8).map { String(cString: $0) }
            let gmMemberJID = sqlite3_column_text(stmt, 9).map { String(cString: $0) }
            let gmContactName = sqlite3_column_text(stmt, 10).map { String(cString: $0) }
            let gmFirstName = sqlite3_column_text(stmt, 11).map { String(cString: $0) }
            let gmPushName = sqlite3_column_text(stmt, 12).map { String(cString: $0) }

            let sender = isFromMe ? "You" : resolveSenderName(
                memberJID: gmMemberJID,
                fromJID: msgFromJID,
                memberContactName: gmContactName,
                memberFirstName: gmFirstName,
                memberPushName: gmPushName,
                messagePushName: msgPushName,
                directory: senderDirectory
            )

            let rawTS = formatter.string(from: msgDate)
            let urls = parser.extractURLs(from: text)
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
                attachments: Array(Set(attachments))
            ))
        }

        return results
    }

    private struct SenderDirectory {
        var savedNamesByJID: [String: String] = [:]
        var pushNamesByJID: [String: String] = [:]
        var alternateJIDs: [String: Set<String>] = [:]

        mutating func link(_ a: String, _ b: String) {
            let la = a.lowercased()
            let lb = b.lowercased()
            guard !la.isEmpty, !lb.isEmpty, la != lb else { return }
            alternateJIDs[la, default: []].insert(lb)
            alternateJIDs[lb, default: []].insert(la)
        }
    }

    /// Loads saved contact names and WhatsApp profile push names ("~Name") from
    /// `ChatStorage.sqlite` and sibling `ContactsV2.sqlite` inside the same authorized folder.
    private func loadSenderDirectory(chatDB: OpaquePointer?, baseFolder: URL) -> SenderDirectory {
        var dir = SenderDirectory()

        // 1) ZWAPROFILEPUSHNAME inside ChatStorage.sqlite (unsaved users' WhatsApp profile names)
        let pushCols = tableColumns(chatDB, table: "ZWAPROFILEPUSHNAME")
        if pushCols.contains("ZJID") && pushCols.contains("ZPUSHNAME") {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(chatDB, "SELECT ZJID, ZPUSHNAME FROM ZWAPROFILEPUSHNAME WHERE ZPUSHNAME IS NOT NULL;", -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let jidC = sqlite3_column_text(stmt, 0),
                          let nameC = sqlite3_column_text(stmt, 1) else { continue }
                    let jid = String(cString: jidC).lowercased()
                    if let clean = cleanHumanName(String(cString: nameC)) {
                        dir.pushNamesByJID[jid] = clean
                    }
                }
            }
            sqlite3_finalize(stmt)
        }

        // 2) 1:1 ZWACHATSESSION rows (saved or push name shown on direct chats)
        let sessCols = tableColumns(chatDB, table: "ZWACHATSESSION")
        if sessCols.contains("ZCONTACTJID") && sessCols.contains("ZPARTNERNAME") {
            var stmt: OpaquePointer?
            let lidSelect = sessCols.contains("ZLID") ? ", ZLID" : ", NULL"
            let sql = "SELECT ZCONTACTJID, ZPARTNERNAME\(lidSelect) FROM ZWACHATSESSION WHERE ZCONTACTJID NOT LIKE '%@g.us' AND ZPARTNERNAME IS NOT NULL;"
            if sqlite3_prepare_v2(chatDB, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let jidC = sqlite3_column_text(stmt, 0),
                          let nameC = sqlite3_column_text(stmt, 1) else { continue }
                    let jid = String(cString: jidC).lowercased()
                    if let lidC = sqlite3_column_text(stmt, 2) {
                        let lid = String(cString: lidC).lowercased()
                        if !lid.isEmpty && jid.contains("@s.whatsapp.net") {
                            dir.link(lid, jid)
                        }
                    }
                    if let clean = cleanHumanName(String(cString: nameC)), dir.pushNamesByJID[jid] == nil {
                        dir.pushNamesByJID[jid] = clean
                    }
                }
            }
            sqlite3_finalize(stmt)
        }

        // 3) Sibling ContactsV2.sqlite (same already-authorized WhatsApp folder)
        let contactsURL = baseFolder.appendingPathComponent("ContactsV2.sqlite")
        if let contactsDB = openReadOnlyDatabase(at: contactsURL) {
            defer { sqlite3_close(contactsDB) }
            let cols = tableColumns(contactsDB, table: "ZWAADDRESSBOOKCONTACT")
            if !cols.isEmpty {
                let fullExpr = cols.contains("ZFULLNAME") ? "ZFULLNAME" : "NULL"
                let givenExpr = cols.contains("ZGIVENNAME") ? "ZGIVENNAME" : "NULL"
                let pushExpr = cols.contains("ZPUSHNAME") ? "ZPUSHNAME" : "NULL"
                let waIDExpr = cols.contains("ZWHATSAPPID") ? "ZWHATSAPPID" : "NULL"
                let lidExpr = cols.contains("ZLID") ? "ZLID" : "NULL"
                let phoneExpr = cols.contains("ZPHONENUMBER") ? "ZPHONENUMBER" : "NULL"

                let sql = "SELECT \(waIDExpr), \(lidExpr), \(phoneExpr), \(fullExpr), \(givenExpr), \(pushExpr) FROM ZWAADDRESSBOOKCONTACT;"
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(contactsDB, sql, -1, &stmt, nil) == SQLITE_OK {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let waID = sqlite3_column_text(stmt, 0).map { String(cString: $0).lowercased() }
                        let lid = sqlite3_column_text(stmt, 1).map { String(cString: $0).lowercased() }
                        let phone = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
                        let full = sqlite3_column_text(stmt, 3).flatMap { cleanHumanName(String(cString: $0)) }
                        let given = sqlite3_column_text(stmt, 4).flatMap { cleanHumanName(String(cString: $0)) }
                        let push = sqlite3_column_text(stmt, 5).flatMap { cleanHumanName(String(cString: $0)) }

                        if let lid, !lid.isEmpty, let waID, !waID.isEmpty {
                            dir.link(lid, waID)
                        } else if let lid, !lid.isEmpty, let phone {
                            let digits = phone.filter(\.isNumber)
                            if !digits.isEmpty {
                                dir.link(lid, "\(digits)@s.whatsapp.net")
                            }
                        }

                        var keys: [String] = []
                        if let waID, !waID.isEmpty { keys.append(waID) }
                        if let lid, !lid.isEmpty { keys.append(lid) }
                        if let phone {
                            let digits = phone.filter(\.isNumber)
                            if !digits.isEmpty { keys.append("\(digits)@s.whatsapp.net") }
                        }

                        for key in keys {
                            if let saved = full ?? given, dir.savedNamesByJID[key] == nil {
                                dir.savedNamesByJID[key] = saved
                            }
                            if let push, dir.pushNamesByJID[key] == nil {
                                dir.pushNamesByJID[key] = push
                            }
                        }
                    }
                }
                sqlite3_finalize(stmt)
            }
        }

        return dir
    }

    private func resolveSenderName(
        memberJID: String?,
        fromJID: String?,
        memberContactName: String?,
        memberFirstName: String?,
        memberPushName: String?,
        messagePushName: String?,
        directory: SenderDirectory
    ) -> String {
        // 1) Explicit saved contact name on group member record
        if let saved = cleanHumanName(memberContactName) { return saved }

        // Gather all candidate JIDs (including bidirectional LID <-> phone JID links)
        var candidateJIDs: [String] = []
        for raw in [memberJID, fromJID] {
            guard let lower = raw?.lowercased(), !lower.isEmpty else { continue }
            if !candidateJIDs.contains(lower) { candidateJIDs.append(lower) }
            if let linked = directory.alternateJIDs[lower] {
                for alt in linked where !candidateJIDs.contains(alt) {
                    candidateJIDs.append(alt)
                }
            }
        }

        // 2) Saved contact name from ContactsV2.sqlite
        for jid in candidateJIDs {
            if let saved = directory.savedNamesByJID[jid] { return saved }
        }

        // 3) WhatsApp profile push name ("~Name") from ZWAPROFILEPUSHNAME / ZWACHATSESSION / ContactsV2.sqlite
        for jid in candidateJIDs {
            if let push = directory.pushNamesByJID[jid] { return push }
        }

        // 4) Clean non-encoded names on group member or message row
        if let first = cleanHumanName(memberFirstName) { return first }
        if let gmPush = cleanHumanName(memberPushName) { return gmPush }
        if let msgPush = cleanHumanName(messagePushName) { return msgPush }

        // 5) Readable phone number fallback for unsaved contacts with no push name
        for jid in candidateJIDs {
            if let formatted = formatPhoneJID(jid) { return formatted }
        }

        return "Unknown Member"
    }

    /// Rejects raw JIDs, base64 protobuf metadata blobs (e.g. `COySotkGIABIAZABAPABAtgCzOif17TjmAM=`),
    /// and empty placeholders so only readable human names pass through.
    private func cleanHumanName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != "Member" else {
            return nil
        }
        if trimmed.contains("@g.us") || trimmed.contains("@s.whatsapp.net") || trimmed.contains("@lid") {
            return nil
        }
        if isLikelyEncodedMetadata(trimmed) {
            return nil
        }
        return trimmed
    }

    private func isLikelyEncodedMetadata(_ value: String) -> Bool {
        if value.contains(" ") || value.count < 16 {
            return false
        }
        let base64Chars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=_-")
        guard value.unicodeScalars.allSatisfy({ base64Chars.contains($0) }) else {
            return false
        }
        if value.hasSuffix("=") {
            return true
        }
        // Check if decoding base64 produces binary protobuf bytes instead of printable text
        if let data = Data(base64Encoded: value), !data.isEmpty {
            let printableCount = data.filter { $0 >= 0x20 && $0 <= 0x7E }.count
            if Double(printableCount) / Double(data.count) < 0.85 {
                return true
            }
        }
        return false
    }

    private func formatPhoneJID(_ jid: String) -> String? {
        guard jid.hasSuffix("@s.whatsapp.net"),
              let atIdx = jid.firstIndex(of: "@") else {
            return nil
        }
        let digits = String(jid[..<atIdx]).filter(\.isNumber)
        guard digits.count >= 10 && digits.count <= 15 else { return nil }
        if digits.count == 12 && digits.hasPrefix("91") {
            return "+91 \(digits.dropFirst(2))"
        }
        return "+\(digits)"
    }

    private func tableColumns(_ db: OpaquePointer?, table: String) -> Set<String> {
        var cols: Set<String> = []
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK else {
            return cols
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let nameC = sqlite3_column_text(stmt, 1) {
                cols.insert(String(cString: nameC).uppercased())
            }
        }
        return cols
    }

    private func resolvePDFURL(localPath: String, baseFolder: URL) -> URL? {
        let candidates = [
            baseFolder.appendingPathComponent("Message/\(localPath)"),
            baseFolder.appendingPathComponent(localPath),
            URL(fileURLWithPath: localPath)
        ]
        return candidates.first { FileManager.default.isReadableFile(atPath: $0.path) }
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
}
