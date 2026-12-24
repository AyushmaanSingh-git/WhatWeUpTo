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
        assertTrue(report.studyMaterials.count >= 4, "Expected >=4 study materials")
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
