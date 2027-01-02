import XCTest

final class TiMaiCoreTests: XCTestCase {
    func testTokenizerAndSearchEngine() {
        let tokens = TiMaiTokenizer.tokenize("SwiftUI 是 iOS 15.4 开发框架！")
        XCTAssertTrue(tokens.contains("swiftui"))
        XCTAssertTrue(tokens.contains("ios"))
        XCTAssertTrue(tokens.contains("15"))
        XCTAssertTrue(tokens.contains("开"))
        XCTAssertTrue(tokens.contains("发"))
        XCTAssertTrue(tokens.contains("开发"))

        let bank = QuestionBank(tid: "b1", title: "测试题库")
        let q1 = QuestionItem(qid: "q1", tid: "b1", question: "计算机中 CPU 的中文全称是什么？", options: ["中央处理器", "内存"], answer: "A")
        let q2 = QuestionItem(qid: "q2", tid: "b1", question: "中华人民共和国首都是哪座城市？", options: ["上海", "北京"], answer: "B")
        XCTAssertEqual(q1.formattedAnswerDisplay, "A. 中央处理器")

        let engine = SearchEngine()
        engine.rebuild(banks: [bank], questions: [q1, q2])

        // OCR-like noisy query with punctuation & dropped characters
        let hits = engine.search(query: "计算机 CPU 中文全称", topN: 3)
        XCTAssertEqual(hits.first?.item.qid, "q1")
        XCTAssertGreaterThan(hits.first?.score ?? 0, 0.5)

        // Bank scope filter
        let filteredEmpty = engine.search(query: "CPU 中文全称", allowedBankIDs: ["nonexistent"], topN: 3)
        XCTAssertTrue(filteredEmpty.isEmpty)
    }

    func testTXTParserBlockAndTrueFalse() {
        let txt = """
        1. 以下哪项属于编程语言？
        A. Swift
        B. JPEG
        C. MP4
        答案：A
        解析：Swift 是 Apple 推出的编程语言。

        2. 地球绕着太阳公转。
        答案：对
        """
        let drafts = QuestionImportParser.parseTXT(txt)
        XCTAssertEqual(drafts.count, 2)
        XCTAssertEqual(drafts[0].type, .singleChoice)
        XCTAssertEqual(drafts[0].options.count, 3)
        XCTAssertEqual(drafts[0].answer, "A")
        XCTAssertEqual(drafts[0].note, "Swift 是 Apple 推出的编程语言。")

        XCTAssertEqual(drafts[1].type, .trueFalse)
        XCTAssertEqual(drafts[1].options, ["正确", "错误"])
        XCTAssertEqual(drafts[1].answer, "正确")
    }

    func testCSVAndJSONParsers() throws {
        let csv = QuestionImportParser.sampleCSV
        let csvRes = try QuestionImportParser.parseData(Data(csv.utf8), fileExtension: "csv", suggestedTitle: "CSV测")
        guard case .questions(_, let csvItems) = csvRes else {
            return XCTFail("Expected questions from CSV")
        }
        XCTAssertEqual(csvItems.count, 3)
        XCTAssertEqual(csvItems[0].type, .singleChoice)
        XCTAssertEqual(csvItems[1].type, .multiChoice)
        XCTAssertEqual(csvItems[2].type, .trueFalse)

        let legacyJSON = #"[{"q":"测试题干","a":"选项一|选项二","ans":"B"}]"#
        let jsonItems = QuestionImportParser.parseJSON(Data(legacyJSON.utf8))
        XCTAssertEqual(jsonItems.count, 1)
        XCTAssertEqual(jsonItems[0].options, ["选项一", "选项二"])
        XCTAssertEqual(jsonItems[0].answer, "B")
    }

    func testMiniZipRoundTripAndXLSXParser() throws {
        let sharedStrings = """
        <?xml version="1.0" encoding="UTF-8"?>
        <sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <si><t>题干</t></si>
          <si><t>答案</t></si>
          <si><t>1+1等于几？</t></si>
          <si><t>2</t></si>
        </sst>
        """
        let sheet1 = """
        <?xml version="1.0" encoding="UTF-8"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData>
            <row r="1">
              <c r="A1" t="s"><v>0</v></c>
              <c r="B1" t="s"><v>1</v></c>
            </row>
            <row r="2">
              <c r="A2" t="s"><v>2</v></c>
              <c r="B2" t="s"><v>3</v></c>
            </row>
          </sheetData>
        </worksheet>
        """
        let xlsx = MiniZip.createArchive(files: [
            (name: "xl/sharedStrings.xml", data: Data(sharedStrings.utf8)),
            (name: "xl/worksheets/sheet1.xml", data: Data(sheet1.utf8))
        ])
        let rows = try QuestionImportParser.parseXLSXRows(xlsx)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1], ["1+1等于几？", "2"])

        let drafts = QuestionImportParser.mapTableRows(rows)
        XCTAssertEqual(drafts.count, 1)
        XCTAssertEqual(drafts[0].question, "1+1等于几？")
        XCTAssertEqual(drafts[0].answer, "2")
    }

    func testDatabaseCRUDAndBackupRestore() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("timai_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let db = TiMaiDatabase(url: tempURL)
        // Auto-seeded sample bank exists
        XCTAssertGreaterThanOrEqual(db.fetchBanks().count, 1)

        let customBank = QuestionBank(tid: "t1", title: "自定义测试")
        let qs = [
            QuestionItem(qid: "t1-1", tid: "t1", question: "苹果公司总部位于哪里？", options: ["库比蒂诺", "西雅图"], answer: "A")
        ]
        XCTAssertTrue(db.saveBank(customBank, questions: qs))
        db.setQuestionFlag(qid: "t1-1", isWrong: true, isFavorite: true)
        db.saveExplanation(cacheKey: "t1:t1-1", text: "Apple Park 位于加州库比蒂诺。")
        db.savePosition(ExercisePosition(tid: "t1", mode: .sequential, currentIndex: 0))

        let stats = db.fetchStats(tid: "t1")
        XCTAssertEqual(stats.total, 1)
        XCTAssertEqual(stats.wrongCount, 1)
        XCTAssertEqual(stats.favoriteCount, 1)

        let backup = db.exportBackup(bankIDs: ["t1"])
        db.deleteBank(tid: "t1")
        XCTAssertNil(db.fetchBank(tid: "t1"))

        let restored = db.restoreBackup(backup)
        XCTAssertEqual(restored.importedBanks, 1)
        XCTAssertEqual(restored.importedQuestions, 1)
        XCTAssertEqual(db.fetchExplanation(cacheKey: "t1:t1-1"), "Apple Park 位于加州库比蒂诺。")
    }

    func testSocketFrameProtocolRoundTripAndResync() {
        let p1 = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02])
        let p2 = Data("hello timai".utf8)
        var stream = Data([0xDE, 0xAD]) // leading noise
        stream.append(SocketFrameProtocol.encode(type: .jpegFrame, payload: p1))
        stream.append(SocketFrameProtocol.encode(type: .quickResultJSON, payload: p2))

        let frames = SocketFrameProtocol.decodeStream(&stream)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[0], SocketFrame(type: .jpegFrame, payload: p1))
        XCTAssertEqual(frames[1], SocketFrame(type: .quickResultJSON, payload: p2))
        XCTAssertTrue(stream.isEmpty)
    }
}
