import Foundation
import SQLite3
import WhatWeUptoCore
import WhatWeUptoServer

func assertTrue(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct WhatWeUptoVerify {
    static func main() async throws {
        try testParser()
        testNoiseFilter()
        await testAnalyzer()
        try await testStoreReadUnreadAndInboxWatcher()
        try await testWhatsAppSQLiteBaselineStartFromNow()
        try await testHTTPServerRoutes()
        print("ALL 6 VERIFICATION SUITES PASSED")
    }

    static func testParser() throws {
        let chat = """
        09/12/2026, 9:10\u{202F}am - Prof. Meera: DSA Assignment 3 is due Friday.
        Submit PDF on LMS before 11:59 PM.
        [09/12/26, 9:15:10 AM] Rohan: bhai notes here https://drive.google.com/drive/folders/abc
        [09/12/26, 9:16:00 AM] Dept: <attached: Midsem_Schedule.pdf>
        """
        let messages = WhatsAppParser().parse(chat, group: .unofficial)
        assertTrue(messages.count == 3, "Expected 3 parsed messages, got \(messages.count)")
        assertTrue(messages[0].sender == "Prof. Meera", "Sender mismatch")
        assertTrue(messages[0].text.contains("Submit PDF on LMS"), "Multiline continuation missing")
        assertTrue(messages[1].urls == ["https://drive.google.com/drive/folders/abc"], "URL extraction mismatch")
        assertTrue(messages[2].attachments == ["Midsem_Schedule.pdf"], "Attachment extraction mismatch")
        print("PASS: testParser")
    }

    static func testNoiseFilter() {
        let messages = WhatsAppParser().parse(SampleData.unofficialChat, group: .unofficial)
        let classified = NoiseFilter().classify(messages)
        let signals = classified.filter { $0.decision == .signal }
        let noise = classified.filter { $0.decision == .noise }

        assertTrue(signals.count >= 4, "Expected >=4 signals in unofficial chat, got \(signals.count)")
        assertTrue(signals.contains { $0.message.sender == "Priya" }, "Priya exam tip dropped")
        assertTrue(signals.contains { $0.message.sender == "Ananya" }, "Ananya Drive link dropped")
        assertTrue(signals.contains { $0.message.sender == "Siddharth" }, "Siddharth postponement dropped")
        assertTrue(signals.contains { $0.message.sender == "Megha" }, "Megha YouTube playlist dropped")
        assertTrue(noise.count >= 12, "Expected >=12 noise messages dropped, got \(noise.count)")
        assertTrue(!signals.contains { $0.message.text.contains("valorant") }, "Valorant banter leaked")
        assertTrue(!signals.contains { $0.message.text.contains("samosa") }, "Samosa banter leaked")
        print("PASS: testNoiseFilter")
    }

    static func testAnalyzer() async {
        let analyzer = WhatWeUptoAnalyzer()
        let report = await analyzer.analyze(
            officialText: SampleData.officialChat,
            unofficialText: SampleData.unofficialChat
        )
        assertTrue(report.stats.totalMessages > 25, "Expected >25 total messages")
        assertTrue(report.stats.noiseReductionPercent > 45, "Expected >45% noise reduction")
        assertTrue(!report.feedItems.isEmpty, "Expected feedItems")
        assertTrue(!report.todos.isEmpty, "Expected todos")
        assertTrue(!report.deadlines.isEmpty, "Expected deadlines")
        assertTrue(!report.updates.isEmpty, "Expected updates")
        assertTrue(!report.studyMaterials.isEmpty && report.studyMaterials.count >= 4, "Expected >=4 study materials")
        assertTrue(report.feedItems.allSatisfy { !($0.fullMessage ?? "").isEmpty }, "Expected fullMessage populated on feedItems")

        // Verify relative dates resolve strictly against the MESSAGE SENT date, not today's clock
        let cal = Calendar(identifier: .gregorian)
        let sentDec2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10, minute: 30))!
        let extractor = LocalExtractor()
        let tmr = extractor.extractDueDate(from: "Bring both TCS 101 assignments tomorrow", relativeTo: sentDec2)
        assertTrue(tmr.dueText == "3 Dec 2026", "Expected 'tomorrow' sent 2 Dec 2026 to resolve to '3 Dec 2026', got '\(tmr.dueText)'")
        assertTrue(tmr.basis?.contains("2 Dec 2026") == true, "Expected dueBasis to cite sent date 2 Dec 2026, got '\(tmr.basis ?? "nil")'")

        let tod = extractor.extractDueDate(from: "Reminder I will close this form today", relativeTo: sentDec2)
        assertTrue(tod.dueText == "2 Dec 2026", "Expected 'today' sent 2 Dec 2026 to resolve to '2 Dec 2026', got '\(tod.dueText)'")

        // Regression test: "2 Decisions" must NOT match December!
        let decWord = extractor.extractDueDate(from: "Here are 2 decisions for revision notes", relativeTo: sentDec2)
        assertTrue(decWord.date == nil, "'2 decisions' falsely parsed as date: \(decWord.dueText)")

        // Verify tone detection (strict -> Important, normal -> General)
        assertTrue(extractor.detectTone("STRICTLY MANDATORY: zero marks will be awarded without submission", lower: "strictly mandatory: zero marks will be awarded without submission") == .strict, "Strict tone not detected")
        assertTrue(extractor.detectTone("Here are reference slides for chapter 3 for your reading", lower: "here are reference slides for chapter 3 for your reading") == .normal, "Normal tone falsely flagged strict")

        // Verify event consolidation: reminder + date postponement merge into 1 checkbox with dateHistory
        let dec20 = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 10))!
        let dec24 = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 11))!
        let msgA = ChatMessage(id: "m1", timestamp: dec20, rawTimestamp: "2026-12-20T10:00:00Z", sender: "Prof. Rao", text: "TCS 101 Assignment 2 deadline is 1 January 2027", group: .official, groupName: "CSE Official")
        let msgB = ChatMessage(id: "m2", timestamp: dec24, rawTimestamp: "2026-12-24T11:00:00Z", sender: "Prof. Rao", text: "Reminder: TCS 101 Assignment 2 deadline is postponed to 5 January 2027", group: .official, groupName: "CSE Official")
        let msgOther = ChatMessage(id: "m3", timestamp: dec24, rawTimestamp: "2026-12-24T12:00:00Z", sender: "Prof. Rao", text: "TCS 101 Assignment 1 submission deadline is 10 January 2027", group: .official, groupName: "CSE Official")

        let consolidated = await analyzer.analyze(messages: [msgA, msgB, msgOther], config: LLMConfig(provider: .localOnly))
        assertTrue(consolidated.feedItems.count == 2, "Expected Assignment 2 reminder/postponement to merge while keeping Assignment 1 separate; got \(consolidated.feedItems.count)")
        guard let assign2 = consolidated.feedItems.first(where: { $0.dueText == "5 Jan 2027" }) else {
            assertTrue(false, "Expected merged Assignment 2 with postponed due date '5 Jan 2027'")
            return
        }
        assertTrue((assign2.reminderCount ?? 0) >= 1, "Expected reminderCount >= 1 on merged event")
        assertTrue(assign2.dateHistory?.first?.previousDueText == "1 Jan 2027", "Expected previous due date '1 Jan 2027' in dateHistory")
        assertTrue(assign2.dateHistory?.first?.reason == "Postponed", "Expected reason 'Postponed', got '\(assign2.dateHistory?.first?.reason ?? "nil")'")
        assertTrue(assign2.fullMessage?.contains("postponed to 5 January 2027") == true, "Expected latest message on top")

        // Regression test from real screenshots: unrelated messages from SAME teacher must NEVER mix together!
        let d2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 20, minute: 39))!
        let d3 = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 8, minute: 46))!
        let d4 = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 23, minute: 2))!
        let d12 = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 8, minute: 43))!
        let d15 = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 16, minute: 12))!
        let sepMsgs = [
            ChatMessage(id: "s1", timestamp: d2, rawTimestamp: "2026-12-02T20:39:00Z", sender: "Dr. Swati Devliyal", text: "Bring both TCS 101 assignments tomorrow.", group: .official, groupName: "Section_B_I_2026"),
            ChatMessage(id: "s2", timestamp: d3, rawTimestamp: "2026-12-03T08:46:00Z", sender: "Nishtha ma'am", text: "*EXAMINATION VENUE* Date: 3 December 2026 MORNING SHIFT Reporting Time: 8:45 AM. Strict compliance is mandatory.", group: .official, groupName: "Section_B_I_2026"),
            ChatMessage(id: "s3", timestamp: d4, rawTimestamp: "2026-12-04T23:02:00Z", sender: "Nishtha ma'am", text: "Important Notice – GP Marks. All (G1) students are required to submit the certificates for GP Marks. Last Date: 7 December 2026.", group: .official, groupName: "Section_B_I_2026"),
            ChatMessage(id: "s4", timestamp: d12, rawTimestamp: "2026-12-12T08:43:00Z", sender: "Nishtha ma'am", text: "Dear Students, The Mid-Term and End-Term marks of TCS 101 and PCS 151 have been shared. If marked absent, report the discrepancy via Google Form. Deadline: 12 December 2026.", group: .official, groupName: "Section_B_I_2026"),
            ChatMessage(id: "s5", timestamp: d15, rawTimestamp: "2026-12-15T16:12:00Z", sender: "Dr. Swati Devliyal", text: "Dear Students, The marks for Sessional Test 1 and Sessional Test 2 have been shared in the attached PDF. Check your marks carefully.", group: .official, groupName: "Section_B_I_2026")
        ]
        let sepReport = await analyzer.analyze(messages: sepMsgs, config: LLMConfig(provider: .localOnly))
        assertTrue(sepReport.feedItems.count == 5, "Unrelated messages from same teachers were mixed! Expected 5 separate items, got \(sepReport.feedItems.count)")

        // Verify PDFNoticeScanner skips marks sheets and only extracts actual notices
        let tempPDFDir = FileManager.default.temporaryDirectory.appendingPathComponent("WhatWeUptoPDF-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempPDFDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempPDFDir) }
        let marksPDFURL = tempPDFDir.appendingPathComponent("TCS_PCS_Online_Test_Marks.pdf")
        try? Data().write(to: marksPDFURL)
        let marksCheck = PDFNoticeScanner().inspect(url: marksPDFURL, displayName: "TCS_PCS_Online_Test_Marks.pdf")
        if case .nonNotice(_, let summary) = marksCheck {
            assertTrue(summary.lowercased().contains("marks"), "Expected marks PDF summary to direct user to WhatsApp PDF")
        } else {
            assertTrue(false, "Marks PDF must NOT be treated as a notice")
        }

        let md = analyzer.formatMarkdown(report)
        assertTrue(md.contains("# WhatWeUpTo! Summary"), "Markdown missing WhatWeUpTo! header")
        print("PASS: testAnalyzer")
    }

    static func testStoreReadUnreadAndInboxWatcher() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhatWeUptoVerify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = WorkspaceStore(baseDirectory: tempDir)
        try SampleData.officialChat.write(
            to: store.officialInboxURL.appendingPathComponent("official.txt"),
            atomically: true,
            encoding: .utf8
        )
        try SampleData.unofficialChat.write(
            to: store.unofficialInboxURL.appendingPathComponent("unofficial.txt"),
            atomically: true,
            encoding: .utf8
        )

        let firstScan = await store.scanInboxIfNeeded()
        assertTrue(firstScan, "First inbox scan should ingest")
        let secondScan = await store.scanInboxIfNeeded()
        assertTrue(!secondScan, "Second inbox scan should be idempotent")

        let report = await store.currentReport()
        let initialUnread = report.unreadFeedItems.count
        guard let firstFeed = report.unreadFeedItems.first else {
            assertTrue(false, "Expected unread feed items")
            return
        }

        let afterRead = await store.markFeedItemRead(id: firstFeed.id)
        assertTrue(afterRead.unreadFeedItems.count == initialUnread - 1, "Read item should disappear from unreadFeedItems")
        assertTrue(afterRead.readFeedItems.contains { $0.id == firstFeed.id }, "Read item should be in readFeedItems")

        // Re-ingesting must NOT bring back read items or delete unread items
        let reingested = await store.ingest(
            officialText: SampleData.officialChat,
            unofficialText: SampleData.unofficialChat
        )
        assertTrue(reingested.unreadFeedItems.count == initialUnread - 1, "Read item resurfaced after reingest")

        let restored = await store.markFeedItemUnread(id: firstFeed.id)
        assertTrue(restored.unreadFeedItems.count == initialUnread, "Unread restore failed")

        // Verify clearAll(preserveBaseline: true) wipes unread + seen + history while keeping trackingStartedAt
        let savedBaseline = Date(timeIntervalSince1970: 1_796_000_000)
        _ = await store.setBaseline(to: savedBaseline, clearExistingItems: false)
        _ = await store.markFeedItemRead(id: firstFeed.id)
        let cleared = await store.clearAll(preserveBaseline: true)
        assertTrue(cleared.unreadFeedItems.isEmpty && cleared.readFeedItems.isEmpty && cleared.readItemIDs.isEmpty && cleared.processedMessageIDs.isEmpty, "clearAll did not clear unread, seen, and history")
        assertTrue(abs(cleared.trackingStartedAt.timeIntervalSince(savedBaseline)) < 1, "clearAll(preserveBaseline: true) did not preserve baseline date")
        print("PASS: testStoreReadUnreadAndInboxWatcher")
    }

    static func testWhatsAppSQLiteBaselineStartFromNow() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhatWeUptoSQLite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("ChatStorage.sqlite")
        var db: OpaquePointer?
        assertTrue(sqlite3_open(dbURL.path, &db) == SQLITE_OK, "Failed to create test sqlite DB")
        defer { sqlite3_close(db) }

        let baseline = Date()
        let oldTs = baseline.addingTimeInterval(-3600).timeIntervalSinceReferenceDate
        let newTs = baseline.addingTimeInterval(120).timeIntervalSinceReferenceDate

        let schema = """
        CREATE TABLE ZWACHATSESSION (Z_PK INTEGER PRIMARY KEY, ZCONTACTJID TEXT, ZPARTNERNAME TEXT, ZSESSIONTYPE INTEGER, ZLASTMESSAGEDATE REAL);
        CREATE TABLE ZWAMESSAGE (Z_PK INTEGER PRIMARY KEY, ZCHATSESSION INTEGER, ZTEXT TEXT, ZMESSAGEDATE REAL, ZFROMJID TEXT, ZISFROMME INTEGER, ZPUSHNAME TEXT);
        INSERT INTO ZWACHATSESSION VALUES (1, '12345@g.us', 'CSE Official Notices', 1, \(newTs));
        INSERT INTO ZWACHATSESSION VALUES (2, '67890@g.us', 'CSE Unofficial Bakchodi', 1, \(newTs));
        INSERT INTO ZWAMESSAGE VALUES (1, 1, 'OLD MESSAGE: Submit lab 1 last month deadline', \(oldTs), 'prof@s.whatsapp.net', 0, 'Prof');
        INSERT INTO ZWAMESSAGE VALUES (2, 1, 'DSA Assignment 4 deadline is tomorrow 11:59 PM', \(newTs), 'prof@s.whatsapp.net', 0, 'Prof');
        INSERT INTO ZWAMESSAGE VALUES (3, 2, 'gm bhai', \(newTs), 'rohan@s.whatsapp.net', 0, 'Rohan');
        INSERT INTO ZWAMESSAGE VALUES (4, 2, 'DBMS viva postponed to Friday, notes: https://drive.google.com/drive/folders/dbms', \(newTs + 5), 'ananya@s.whatsapp.net', 0, 'Ananya');
        """
        assertTrue(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK, "Failed to populate test sqlite DB")

        let store = WorkspaceStore(baseDirectory: tempDir.appendingPathComponent("store", isDirectory: true))
        var cfg = await store.currentConfig()
        cfg.provider = .localOnly
        await store.updateConfig(cfg)
        _ = await store.resetBaselineToNow(clearExistingItems: true)

        // Newly discovered groups must default to unchecked (`isEnabled == false`)
        let discovered = await store.refreshWhatsAppGroups(folderURL: dbURL)
        assertTrue(discovered.count == 2, "Expected 2 discovered groups, got \(discovered.count)")
        assertTrue(discovered.allSatisfy { !$0.isEnabled }, "Expected all newly discovered groups to start unchecked")

        // Sync while all groups remain unchecked must ingest nothing
        let syncedWhileUnchecked = await store.syncFromWhatsAppDesktop(folderURL: dbURL)
        assertTrue(!syncedWhileUnchecked, "Expected no sync when all groups are unchecked")

        // Explicitly check the groups, then sync should ingest post-baseline messages
        var updatedCfg = await store.currentConfig()
        for idx in updatedCfg.monitoredGroups.indices {
            updatedCfg.monitoredGroups[idx].isEnabled = true
        }
        await store.updateConfig(updatedCfg)

        // Note: `baseline` above is within milliseconds of `resetBaselineToNow`, while oldTs is -3600s and newTs is +120s
        let synced = await store.syncFromWhatsAppDesktop(folderURL: dbURL)
        assertTrue(synced, "Expected SQLite sync to ingest new messages after enabling groups")

        let report = await store.currentReport()
        assertTrue(report.unreadFeedItems.allSatisfy { !$0.title.contains("OLD MESSAGE") && !$0.details.contains("OLD MESSAGE") }, "Old pre-baseline message leaked!")
        assertTrue(report.unreadFeedItems.contains { $0.title.contains("DSA Assignment 4") }, "New official message missing")
        assertTrue(report.unreadFeedItems.contains { $0.urlOrAttachment?.contains("drive.google.com") == true }, "New unofficial Drive link missing")
        assertTrue(!report.unreadFeedItems.contains { $0.title.contains("gm bhai") }, "Unofficial BS leaked")

        // Moving baseline backward must allow testing with earlier historical messages
        _ = await store.setBaseline(to: baseline.addingTimeInterval(-7200), clearExistingItems: false)
        let syncedEarlier = await store.syncFromWhatsAppDesktop(folderURL: dbURL)
        assertTrue(syncedEarlier, "Expected SQLite sync after backdating baseline to ingest older message")
        let backdatedReport = await store.currentReport()
        assertTrue(backdatedReport.unreadFeedItems.contains { $0.title.contains("OLD MESSAGE") || $0.details.contains("OLD MESSAGE") }, "Backdated baseline did not ingest older message")
        assertTrue(backdatedReport.unreadFeedItems.contains { $0.title.contains("DSA Assignment 4") }, "Existing unread items lost after backdating baseline")

        // Verify unsaved sender push-name resolution & rejection of base64 protobuf metadata in m.ZPUSHNAME
        let pushDBURL = tempDir.appendingPathComponent("PushTest.sqlite")
        var pushDB: OpaquePointer?
        assertTrue(sqlite3_open(pushDBURL.path, &pushDB) == SQLITE_OK, "Failed to create push test DB")
        defer { sqlite3_close(pushDB) }
        let pushSchema = """
        CREATE TABLE ZWACHATSESSION (Z_PK INTEGER PRIMARY KEY, ZCONTACTJID TEXT, ZPARTNERNAME TEXT, ZSESSIONTYPE INTEGER, ZLASTMESSAGEDATE REAL);
        CREATE TABLE ZWAGROUPMEMBER (Z_PK INTEGER PRIMARY KEY, ZMEMBERJID TEXT, ZCONTACTNAME TEXT, ZFIRSTNAME TEXT);
        CREATE TABLE ZWAPROFILEPUSHNAME (Z_PK INTEGER PRIMARY KEY, ZJID TEXT, ZPUSHNAME TEXT);
        CREATE TABLE ZWAMESSAGE (Z_PK INTEGER PRIMARY KEY, ZCHATSESSION INTEGER, ZTEXT TEXT, ZMESSAGEDATE REAL, ZFROMJID TEXT, ZISFROMME INTEGER, ZPUSHNAME TEXT, ZGROUPMEMBER INTEGER);
        INSERT INTO ZWACHATSESSION VALUES (1, '99999@g.us', 'Section_B_I_2026', 1, \(newTs));
        INSERT INTO ZWAGROUPMEMBER VALUES (10, '919811223344@s.whatsapp.net', NULL, NULL);
        INSERT INTO ZWAGROUPMEMBER VALUES (11, '919899887766@s.whatsapp.net', NULL, NULL);
        INSERT INTO ZWAGROUPMEMBER VALUES (12, '123456789012@lid', NULL, NULL);
        INSERT INTO ZWAPROFILEPUSHNAME VALUES (1, '919811223344@s.whatsapp.net', 'Prof. Meera Sharma');
        INSERT INTO ZWAMESSAGE VALUES (1, 1, 'Survey link mandatory today', \(newTs), '919811223344@s.whatsapp.net', 0, 'COySotkGIABIAZABAPABAtgCzOif17TjmAM=', 10);
        INSERT INTO ZWAMESSAGE VALUES (2, 1, 'Check room change', \(newTs + 2), '919899887766@s.whatsapp.net', 0, 'COySotkGIABIAZABAPABAtgCzOif17TjmAM=', 11);
        INSERT INTO ZWAMESSAGE VALUES (3, 1, 'Exam schedule out', \(newTs + 4), '123456789012@lid', 0, 'COySotkGIABIAZABAPABAtgCzOif17TjmAM=', 12);
        """
        assertTrue(sqlite3_exec(pushDB, pushSchema, nil, nil, nil) == SQLITE_OK, "Failed to populate push test DB")
        let reader = WhatsAppDesktopReader()
        let grp = [MonitoredGroup(id: "99999@g.us", name: "Section_B_I_2026", kind: .official, isEnabled: true)]
        let resolvedMsgs = reader.fetchMessages(since: baseline, monitoredGroups: grp, folderURL: pushDBURL)
        assertTrue(resolvedMsgs.count == 3, "Expected 3 resolved push-name test messages, got \(resolvedMsgs.count)")
        assertTrue(resolvedMsgs[0].sender == "Prof. Meera Sharma", "Expected push name 'Prof. Meera Sharma', got '\(resolvedMsgs[0].sender)'")
        assertTrue(resolvedMsgs[1].sender == "+91 9899887766", "Expected formatted phone '+91 9899887766', got '\(resolvedMsgs[1].sender)'")
        assertTrue(resolvedMsgs[2].sender == "Unknown Member", "Expected 'Unknown Member' instead of base64, got '\(resolvedMsgs[2].sender)'")
        print("PASS: testWhatsAppSQLiteBaselineStartFromNow")
    }

    static func testHTTPServerRoutes() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhatWeUptoHTTPVerify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = WorkspaceStore(baseDirectory: tempDir)
        let server = WhatWeUptoHTTPServer(store: store)

        let home = await server.route(HTTPRequest(method: "GET", path: "/"))
        assertTrue(home.statusCode == 200, "Home route failed")
        assertTrue(String(data: home.body, encoding: .utf8)?.contains("WhatWeUpTo!") == true, "HTML missing title")

        let demo = await server.route(HTTPRequest(method: "POST", path: "/api/demo"))
        assertTrue(demo.statusCode == 200, "Demo route failed")

        let dash = await server.route(HTTPRequest(method: "GET", path: "/api/dashboard"))
        assertTrue(dash.statusCode == 200, "Dashboard route failed")
        let dashBody = String(data: dash.body, encoding: .utf8) ?? ""
        assertTrue(dashBody.contains("Midsem_Timetable_2026.pdf"), "Dashboard missing timetable attachment")

        let report = await store.currentReport()
        if let first = report.unreadFeedItems.first {
            let readResp = await server.route(HTTPRequest(method: "POST", path: "/api/items/\(first.id)/read"))
            assertTrue(readResp.statusCode == 200, "Mark read route failed")
            let updated = await store.currentReport()
            assertTrue(!updated.unreadFeedItems.contains { $0.id == first.id }, "Item still unread after /read")
        }
        let customBaselineBody = Data(#"{"date":"2026-12-15T10:30:00Z","sync":false}"#.utf8)
        let baselineResp = await server.route(HTTPRequest(method: "POST", path: "/api/baseline", body: customBaselineBody))
        assertTrue(baselineResp.statusCode == 200, "Custom baseline route failed")
        assertTrue(String(data: baselineResp.body, encoding: .utf8)?.contains("2026-12-15T10:30:00Z") == true, "Custom baseline date not persisted")

        let nowBaselineResp = await server.route(HTTPRequest(method: "POST", path: "/api/baseline/now"))
        assertTrue(nowBaselineResp.statusCode == 200, "Reset baseline now route failed")
        print("PASS: testHTTPServerRoutes")
    }
}
