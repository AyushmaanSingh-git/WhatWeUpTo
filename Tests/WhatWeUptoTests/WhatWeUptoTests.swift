import XCTest
@testable import WhatWeUptoCore
@testable import WhatWeUptoServer

final class WhatWeUptoTests: XCTestCase {

    func testParserHandlesAndroidAndIOSFormatsAndMultiline() {
        let chat = """
        09/12/2026, 9:10\u{202F}am - Prof. Meera: DSA Assignment 3 is due Friday.
        Submit PDF on LMS before 11:59 PM.
        [09/12/26, 9:15:10 AM] Rohan: bhai notes here https://drive.google.com/drive/folders/abc
        [09/12/26, 9:16:00 AM] Dept: <attached: Midsem_Schedule.pdf>
        """

        let parser = WhatsAppParser()
        let messages = parser.parse(chat, group: .unofficial)

        XCTAssertEqual(messages.count, 3)
        XCTAssertEqual(messages[0].sender, "Prof. Meera")
        XCTAssertTrue(messages[0].text.contains("Submit PDF on LMS"))
        XCTAssertEqual(messages[1].urls, ["https://drive.google.com/drive/folders/abc"])
        XCTAssertEqual(messages[2].attachments, ["Midsem_Schedule.pdf"])
    }

    func testNoiseFilterRemovesUnofficialBSButKeepsAcademicGold() {
        let parser = WhatsAppParser()
        let filter = NoiseFilter()

        let messages = parser.parse(SampleData.unofficialChat, group: .unofficial)
        let classified = filter.classify(messages)

        let signals = classified.filter { $0.decision == .signal }
        let noise = classified.filter { $0.decision == .noise }

        // Official-relevant tips/materials in unofficial group must survive:
        // 1) Priya: Midsem topics (AVL, Dijkstra)
        // 2) Ananya: OS notes + PYQs Drive link
        // 3) Siddharth: CN quiz postponed
        // 4) Megha: DBMS YouTube playlist
        XCTAssertGreaterThanOrEqual(signals.count, 4)
        XCTAssertTrue(signals.contains { $0.message.sender == "Priya" })
        XCTAssertTrue(signals.contains { $0.message.sender == "Ananya" })
        XCTAssertTrue(signals.contains { $0.message.sender == "Siddharth" })
        XCTAssertTrue(signals.contains { $0.message.sender == "Megha" })

        // Banter/memes/birthday/valorant must be stripped
        XCTAssertGreaterThanOrEqual(noise.count, 12)
        XCTAssertFalse(signals.contains { $0.message.text.contains("valorant") })
        XCTAssertFalse(signals.contains { $0.message.text.contains("samosa") })
        XCTAssertFalse(signals.contains { $0.message.text.contains("happy birthday") })
    }

    func testAnalyzerEndToEndOnSampleData() async {
        let analyzer = WhatWeUptoAnalyzer()
        let report = await analyzer.analyze(
            officialText: SampleData.officialChat,
            unofficialText: SampleData.unofficialChat
        )

        XCTAssertGreaterThan(report.stats.totalMessages, 25)
        XCTAssertGreaterThan(report.stats.noiseReductionPercent, 45)
        XCTAssertFalse(report.todos.isEmpty)
        XCTAssertFalse(report.deadlines.isEmpty)
        XCTAssertFalse(report.updates.isEmpty)
        XCTAssertGreaterThanOrEqual(report.studyMaterials.count, 4)

        let markdown = analyzer.formatMarkdown(report)
        XCTAssertTrue(markdown.contains("## Deadlines Manager"))
        XCTAssertTrue(markdown.contains("## Study Material Organiser"))
    }

    func testStorePersistenceInboxWatcherAndTodoToggle() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhatWeUptoTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = WorkspaceStore(baseDirectory: tempDir)

        // Drop files into inbox folders to test automation watcher
        let offFile = store.officialInboxURL.appendingPathComponent("official.txt")
        let unoffFile = store.unofficialInboxURL.appendingPathComponent("unofficial.txt")
        try SampleData.officialChat.write(to: offFile, atomically: true, encoding: .utf8)
        try SampleData.unofficialChat.write(to: unoffFile, atomically: true, encoding: .utf8)

        let didIngest = await store.scanInboxIfNeeded()
        XCTAssertTrue(didIngest)

        // Second scan with unchanged files should be a no-op
        let didIngestAgain = await store.scanInboxIfNeeded()
        XCTAssertFalse(didIngestAgain)

        let report = await store.currentReport()
        guard let firstTodo = report.todos.first else {
            return XCTFail("Expected at least one extracted todo")
        }
        XCTAssertFalse(firstTodo.isCompleted)

        let toggled = await store.toggleTodo(id: firstTodo.id)
        XCTAssertTrue(toggled.todos.first(where: { $0.id == firstTodo.id })?.isCompleted == true)

        // Re-ingesting the same content should preserve completed state
        let reingested = await store.ingest(officialText: SampleData.officialChat, unofficialText: SampleData.unofficialChat)
        XCTAssertTrue(reingested.todos.first(where: { $0.id == firstTodo.id })?.isCompleted == true)
    }

    func testHTTPServerRoutes() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhatWeUptoHTTPTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = WorkspaceStore(baseDirectory: tempDir)
        let server = WhatWeUptoHTTPServer(store: store)

        let homeResp = await server.route(HTTPRequest(method: "GET", path: "/"))
        XCTAssertEqual(homeResp.statusCode, 200)
        XCTAssertTrue(String(data: homeResp.body, encoding: .utf8)?.contains("WhatWeUpTo!") == true)

        let demoResp = await server.route(HTTPRequest(method: "POST", path: "/api/demo"))
        XCTAssertEqual(demoResp.statusCode, 200)

        let dashResp = await server.route(HTTPRequest(method: "GET", path: "/api/dashboard"))
        XCTAssertEqual(dashResp.statusCode, 200)
        let dashBody = String(data: dashResp.body, encoding: .utf8) ?? ""
        XCTAssertTrue(dashBody.contains("Midsem_Timetable_2026.pdf"))
        XCTAssertTrue(dashBody.contains("os-notes-pyqs"))
    }
}
