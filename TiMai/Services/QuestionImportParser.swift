import Foundation

public enum ImportParseResult {
    case questions(suggestedTitle: String, items: [ParsedQuestionDraft])
    case backup(BackupArchive)
}

public enum ImportParserError: LocalizedError {
    case unsupportedFormat(String)
    case emptyContent
    case unreadableFile

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext): return "暂不支持「.\(ext)」格式，请使用 TXT、XLSX、CSV、JSON、DOCX 或 .timaibak 备份文件。"
        case .emptyContent: return "未解析到有效题目，请对照「导入格式说明」检查文件排版。"
        case .unreadableFile: return "无法读取该文件，请确认文件已下载到本机。"
        }
    }
}

public enum QuestionImportParser {
    // MARK: - Unified Entry Point

    public static func parseFile(at url: URL) throws -> ImportParseResult {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            throw ImportParserError.unreadableFile
        }
        let ext = url.pathExtension.lowercased()
        let suggestedTitle = url.deletingPathExtension().lastPathComponent
        return try parseData(data, fileExtension: ext, suggestedTitle: suggestedTitle)
    }

    public static func parseData(_ data: Data, fileExtension ext: String, suggestedTitle: String) throws -> ImportParseResult {
        switch ext.lowercased() {
        case "timaibak":
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let archive = try? decoder.decode(BackupArchive.self, from: data) {
                return .backup(archive)
            }
            if let archive = try? JSONDecoder().decode(BackupArchive.self, from: data) {
                return .backup(archive)
            }
            throw ImportParserError.emptyContent
        case "json":
            // Detect TiMai backup JSON automatically too
            let isoDecoder = JSONDecoder()
            isoDecoder.dateDecodingStrategy = .iso8601
            if let archive = try? isoDecoder.decode(BackupArchive.self, from: data), archive.appName == "TiMai" {
                return .backup(archive)
            }
            let items = parseJSON(data)
            guard !items.isEmpty else { throw ImportParserError.emptyContent }
            return .questions(suggestedTitle: suggestedTitle, items: items)
        case "txt", "md", "log":
            let text = decodeTextAuto(data)
            let items = parseTXT(text)
            guard !items.isEmpty else { throw ImportParserError.emptyContent }
            return .questions(suggestedTitle: suggestedTitle, items: items)
        case "csv", "tsv":
            let text = decodeTextAuto(data)
            let delim: Character = ext.lowercased() == "tsv" ? "\t" : ","
            let rows = parseCSVRows(text, delimiter: delim)
            let items = mapTableRows(rows)
            guard !items.isEmpty else { throw ImportParserError.emptyContent }
            return .questions(suggestedTitle: suggestedTitle, items: items)
        case "xlsx":
            let rows = try parseXLSXRows(data)
            let items = mapTableRows(rows)
            guard !items.isEmpty else { throw ImportParserError.emptyContent }
            return .questions(suggestedTitle: suggestedTitle, items: items)
        case "docx":
            let text = try extractDOCXText(data)
            let items = parseTXT(text)
            guard !items.isEmpty else { throw ImportParserError.emptyContent }
            return .questions(suggestedTitle: suggestedTitle, items: items)
        default:
            throw ImportParserError.unsupportedFormat(ext)
        }
    }

    // MARK: - Encoding Detection (UTF-8 / UTF-16 / GB18030)

    public static func decodeTextAuto(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]), let s = String(data: data.dropFirst(3), encoding: .utf8) {
            return s
        }
        if data.starts(with: [0xFF, 0xFE]), let s = String(data: data, encoding: .utf16LittleEndian) {
            return s
        }
        if data.starts(with: [0xFE, 0xFF]), let s = String(data: data, encoding: .utf16BigEndian) {
            return s
        }
        if let s = String(data: data, encoding: .utf8) {
            return s
        }
        let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gbEnc)) {
            return s
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - TXT Parser (Tab-separated & Structured Block Format)

    public static func parseTXT(_ rawText: String) -> [ParsedQuestionDraft] {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }

        // Check if file is primarily TSV (tab-separated lines)
        let nonEmpty = lines.filter { !$0.isEmpty }
        let tabLineCount = nonEmpty.filter { $0.contains("\t") }.count
        if !nonEmpty.isEmpty && Double(tabLineCount) / Double(nonEmpty.count) >= 0.6 {
            let rows = parseCSVRows(normalized, delimiter: "\t")
            let mapped = mapTableRows(rows)
            if !mapped.isEmpty { return mapped }
        }

        // Structured block parser
        var drafts: [ParsedQuestionDraft] = []
        var stemLines: [String] = []
        var options: [String] = []
        var answer: String?
        var noteLines: [String] = []
        var readingNote = false

        func commitCurrent() {
            let rawStem = stemLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawStem.isEmpty else {
                stemLines.removeAll(); options.removeAll(); answer = nil; noteLines.removeAll(); readingNote = false
                return
            }
            var finalStem = stripLeadingIndex(rawStem)
            var finalAns = (answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if finalAns.isEmpty, let inline = extractInlineAnswer(from: finalStem) {
                finalAns = inline.answer
                finalStem = inline.cleanedStem
            }
            guard !finalAns.isEmpty else {
                stemLines.removeAll(); options.removeAll(); answer = nil; noteLines.removeAll(); readingNote = false
                return
            }
            var finalOptions = options
            let inferredType = QuestionType.infer(question: finalStem, options: finalOptions, answer: finalAns)
            if inferredType == .trueFalse {
                if finalOptions.isEmpty { finalOptions = ["正确", "错误"] }
                if let norm = QuestionType.normalizeTrueFalse(finalAns) { finalAns = norm }
            }
            drafts.append(ParsedQuestionDraft(
                question: finalStem,
                options: finalOptions,
                answer: finalAns,
                type: inferredType,
                note: noteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            ))
            stemLines.removeAll(); options.removeAll(); answer = nil; noteLines.removeAll(); readingNote = false
        }

        for line in lines {
            if line.isEmpty {
                if answer != nil { commitCurrent() }
                continue
            }

            // Note / explanation line
            if let noteBody = matchPrefix(line, prefixes: ["解析:", "解析：", "答案解析:", "答案解析：", "备注:", "备注：", "说明:", "说明："]) {
                readingNote = true
                if !noteBody.isEmpty { noteLines.append(noteBody) }
                continue
            }

            // Answer line
            if let ansBody = matchPrefix(line, prefixes: ["正确答案:", "正确答案：", "参考答案:", "参考答案：", "答案:", "答案：", "标准答案:", "标准答案："]) {
                answer = ansBody
                readingNote = false
                continue
            }

            // Option line: A. / A、 / A． / A) / A） / A <text>
            if let opt = matchOptionLine(line) {
                if answer != nil {
                    commitCurrent()
                }
                // Handle single-line multi-options like "A. 1 B. 2 C. 3 D. 4"
                let splitOpts = splitInlineOptions(line)
                if splitOpts.count >= 2 {
                    options.append(contentsOf: splitOpts)
                } else {
                    options.append(opt.text)
                }
                readingNote = false
                continue
            }

            // New numbered question starts after an answer or after options
            if answer != nil || (readingNote && looksLikeNumberedStem(line)) {
                commitCurrent()
            } else if !options.isEmpty && looksLikeNumberedStem(line) {
                commitCurrent()
            }

            if readingNote {
                noteLines.append(line)
            } else {
                stemLines.append(line)
            }
        }
        commitCurrent()
        return drafts
    }

    // MARK: - JSON Parser

    public static func parseJSON(_ data: Data) -> [ParsedQuestionDraft] {
        guard let root = try? JSONSerialization.jsonObject(with: data, options: []) else { return [] }
        let array: [[String: Any]]
        if let arr = root as? [[String: Any]] {
            array = arr
        } else if let dict = root as? [String: Any],
                  let nested = (dict["questions"] ?? dict["items"] ?? dict["data"] ?? dict["list"]) as? [[String: Any]] {
            array = nested
        } else {
            return []
        }

        var drafts: [ParsedQuestionDraft] = []
        for obj in array {
            let q = firstString(in: obj, keys: ["question", "q", "title", "stem", "题目", "题干"]).trimmingCharacters(in: .whitespacesAndNewlines)
            var ans = firstString(in: obj, keys: ["answer", "ans", "rightAnswer", "答案", "正确答案"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty && !ans.isEmpty else { continue }

            var opts: [String] = []
            for key in ["options", "choices", "answers", "a", "选项"] {
                if let arr = obj[key] as? [String] {
                    opts = arr.map { stripOptionPrefix($0) }.filter { !$0.isEmpty }
                    if !opts.isEmpty { break }
                } else if let str = obj[key] as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    opts = splitOptionsString(str)
                    if !opts.isEmpty { break }
                }
            }
            let note = firstString(in: obj, keys: ["note", "explain", "analysis", "解析", "备注"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let inferred = QuestionType.infer(question: q, options: opts, answer: ans)
            if inferred == .trueFalse {
                if opts.isEmpty { opts = ["正确", "错误"] }
                if let norm = QuestionType.normalizeTrueFalse(ans) { ans = norm }
            }
            drafts.append(ParsedQuestionDraft(question: q, options: opts, answer: ans, type: inferred, note: note))
        }
        return drafts
    }

    // MARK: - CSV / TSV Parser (RFC 4180)

    public static func parseCSVRows(_ text: String, delimiter: Character = ",") -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" && field.isEmpty {
                    inQuotes = true
                } else if ch == delimiter {
                    row.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
                    field = ""
                } else if ch == "\n" || ch == "\r" {
                    row.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
                    field = ""
                    if row.contains(where: { !$0.isEmpty }) {
                        rows.append(row)
                    }
                    row = []
                    if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" {
                        i += 1
                    }
                } else {
                    field.append(ch)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            if row.contains(where: { !$0.isEmpty }) {
                rows.append(row)
            }
        }
        return rows
    }

    // MARK: - XLSX Reader (Pure Swift MiniZip + XMLParser)

    public static func parseXLSXRows(_ data: Data) throws -> [[String]] {
        let entries = try MiniZip.readEntries(from: data)
        var sharedStrings: [String] = []
        if let sstEntry = entries.first(where: { $0.name == "xl/sharedStrings.xml" }),
           let sstData = try? MiniZip.extract(sstEntry, from: data) {
            sharedStrings = SharedStringsXMLParser.parse(sstData)
        }

        // Find first worksheet (prefer sheet1.xml)
        let sheetEntry = entries.first(where: { $0.name == "xl/worksheets/sheet1.xml" })
            ?? entries.filter { $0.name.hasPrefix("xl/worksheets/sheet") && $0.name.hasSuffix(".xml") }
                .sorted { $0.name < $1.name }
                .first
        guard let sheetEntry = sheetEntry else {
            throw MiniZip.ZipError.entryNotFound("xl/worksheets/sheet1.xml")
        }
        let sheetData = try MiniZip.extract(sheetEntry, from: data)
        return WorksheetXMLParser.parse(sheetData, sharedStrings: sharedStrings)
    }

    // MARK: - DOCX Text Extractor (Pure Swift MiniZip + XMLParser)

    public static func extractDOCXText(_ data: Data) throws -> String {
        let docData = try MiniZip.extractEntry(named: "word/document.xml", from: data)
        return DocxXMLParser.parse(docData)
    }

    // MARK: - Tabular Column Auto-Mapper

    public static func mapTableRows(_ rows: [[String]]) -> [ParsedQuestionDraft] {
        guard !rows.isEmpty else { return [] }
        let header = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }

        var qIdx: Int?
        var aIdx: Int?
        var optsIdx: Int?
        var noteIdx: Int?
        var typeIdx: Int?
        var optionLetterIndices: [Int] = []

        for (i, h) in header.enumerated() {
            if h.contains("题干") || h.contains("题目") || h == "问题" || h == "question" || h == "q" {
                qIdx = qIdx ?? i
            } else if h.contains("答案") || h == "answer" || h == "ans" {
                aIdx = aIdx ?? i
            } else if h.contains("解析") || h.contains("说明") || h == "explain" || h == "note" {
                noteIdx = noteIdx ?? i
            } else if h.contains("题型") || h == "type" {
                typeIdx = typeIdx ?? i
            } else if h == "选项" || h == "options" || h == "choices" {
                optsIdx = optsIdx ?? i
            } else if h.range(of: #"^(选项)?[a-k]$"#, options: .regularExpression) != nil {
                optionLetterIndices.append(i)
            }
        }

        let hasHeader = (qIdx != nil && aIdx != nil)
        let dataRows = hasHeader ? Array(rows.dropFirst()) : rows

        var drafts: [ParsedQuestionDraft] = []
        for row in dataRows {
            let trimmed = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard trimmed.contains(where: { !$0.isEmpty }) else { continue }

            let q: String
            var ans: String
            var opts: [String] = []
            var note = ""

            if hasHeader, let qi = qIdx, let ai = aIdx, qi < trimmed.count, ai < trimmed.count {
                q = trimmed[qi]
                ans = trimmed[ai]
                if let oi = optsIdx, oi < trimmed.count, !trimmed[oi].isEmpty {
                    opts = splitOptionsString(trimmed[oi])
                } else if !optionLetterIndices.isEmpty {
                    opts = optionLetterIndices.compactMap { $0 < trimmed.count ? stripOptionPrefix(trimmed[$0]) : nil }
                        .filter { !$0.isEmpty }
                }
                if let ni = noteIdx, ni < trimmed.count { note = trimmed[ni] }
            } else {
                // Positional fallback:
                // 2 cols: [question, answer]
                // 3 cols: [question, options, answer] OR if col2 looks like answer letter/TF use [question, options, answer]
                // 4+ cols: [question, answer, A, B, C, D...] OR [question, A, B, C, D, answer]
                guard trimmed.count >= 2 else { continue }
                q = trimmed[0]
                if trimmed.count == 2 {
                    ans = trimmed[1]
                } else if trimmed.count == 3 {
                    if looksLikeAnswer(trimmed[2]) {
                        opts = splitOptionsString(trimmed[1])
                        ans = trimmed[2]
                    } else if looksLikeAnswer(trimmed[1]) {
                        ans = trimmed[1]
                        opts = splitOptionsString(trimmed[2])
                    } else {
                        opts = splitOptionsString(trimmed[1])
                        ans = trimmed[2]
                    }
                } else {
                    if looksLikeAnswer(trimmed.last ?? "") {
                        ans = trimmed.last ?? ""
                        opts = Array(trimmed[1..<(trimmed.count - 1)]).map { stripOptionPrefix($0) }.filter { !$0.isEmpty }
                    } else if looksLikeAnswer(trimmed[1]) {
                        ans = trimmed[1]
                        opts = Array(trimmed[2..<trimmed.count]).map { stripOptionPrefix($0) }.filter { !$0.isEmpty }
                    } else {
                        ans = trimmed[1]
                        opts = Array(trimmed[2..<trimmed.count]).map { stripOptionPrefix($0) }.filter { !$0.isEmpty }
                    }
                }
            }

            guard !q.isEmpty && !ans.isEmpty else { continue }
            let explicitType: QuestionType? = typeIdx.flatMap { ti -> QuestionType? in
                guard ti < trimmed.count else { return nil }
                return parseTypeLabel(trimmed[ti])
            }
            let finalType = explicitType ?? QuestionType.infer(question: q, options: opts, answer: ans)
            if finalType == .trueFalse {
                if opts.isEmpty { opts = ["正确", "错误"] }
                if let norm = QuestionType.normalizeTrueFalse(ans) { ans = norm }
            }
            drafts.append(ParsedQuestionDraft(question: q, options: opts, answer: ans, type: finalType, note: note))
        }
        return drafts
    }

    // MARK: - String Helpers

    private static func matchPrefix(_ line: String, prefixes: [String]) -> String? {
        for p in prefixes {
            if line.hasPrefix(p) {
                return String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func matchOptionLine(_ line: String) -> (letter: String, text: String)? {
        let pattern = #"^([A-Ka-k])\s*[\.、．\)）:：\s]\s*(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count)),
              let lRange = Range(match.range(at: 1), in: line),
              let tRange = Range(match.range(at: 2), in: line) else {
            return nil
        }
        return (String(line[lRange]).uppercased(), String(line[tRange]).trimmingCharacters(in: .whitespaces))
    }

    private static func splitInlineOptions(_ line: String) -> [String] {
        let pattern = #"(?:^|\s)([A-Ka-k])\s*[\.、．\)）]\s*"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let matches = regex.matches(in: line, range: NSRange(location: 0, length: line.utf16.count))
        guard matches.count >= 2 else { return [] }
        var out: [String] = []
        for (idx, m) in matches.enumerated() {
            guard let mr = Range(m.range, in: line) else { continue }
            let start = mr.upperBound
            let end: String.Index
            if idx + 1 < matches.count, let nextRange = Range(matches[idx + 1].range, in: line) {
                end = nextRange.lowerBound
            } else {
                end = line.endIndex
            }
            let text = String(line[start..<end]).trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { out.append(text) }
        }
        return out
    }

    private static func splitOptionsString(_ raw: String) -> [String] {
        if raw.contains("|") {
            return raw.components(separatedBy: "|").map { stripOptionPrefix($0) }.filter { !$0.isEmpty }
        }
        if raw.contains(";") || raw.contains("；") {
            return raw.components(separatedBy: CharacterSet(charactersIn: ";；")).map { stripOptionPrefix($0) }.filter { !$0.isEmpty }
        }
        if raw.contains("\n") {
            return raw.components(separatedBy: "\n").map { stripOptionPrefix($0) }.filter { !$0.isEmpty }
        }
        let inline = splitInlineOptions(raw)
        if inline.count >= 2 { return inline }
        return [stripOptionPrefix(raw)].filter { !$0.isEmpty }
    }

    private static func stripOptionPrefix(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let opt = matchOptionLine(trimmed) { return opt.text }
        return trimmed
    }

    private static func stripLeadingIndex(_ s: String) -> String {
        let pattern = #"^[\(\（]?\d+[\)\）\.、．\s]\s*"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        return regex.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: s.utf16.count), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func looksLikeNumberedStem(_ line: String) -> Bool {
        line.range(of: #"^[\(\（]?\d+[\)\）\.、．]"#, options: .regularExpression) != nil
    }

    private static func looksLikeAnswer(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if t.isEmpty || t.count > 12 { return false }
        if QuestionType.normalizeTrueFalse(t) != nil { return true }
        return t.range(of: #"^[A-K,，、\s]+$"#, options: .regularExpression) != nil
    }

    private static func extractInlineAnswer(from stem: String) -> (cleanedStem: String, answer: String)? {
        let pattern = #"[\(\（]\s*([A-Ka-k]{1,6}|对|错|正确|错误|√|×|✔)\s*[\)\）]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: stem, range: NSRange(location: 0, length: stem.utf16.count))
        guard let last = matches.last,
              let fullRange = Range(last.range, in: stem),
              let ansRange = Range(last.range(at: 1), in: stem) else {
            return nil
        }
        let ans = String(stem[ansRange]).uppercased()
        var cleaned = stem
        cleaned.replaceSubrange(fullRange, with: "（  ）")
        return (cleaned, ans)
    }

    private static func parseTypeLabel(_ s: String) -> QuestionType? {
        if s.contains("单选") { return .singleChoice }
        if s.contains("多选") { return .multiChoice }
        if s.contains("判断") { return .trueFalse }
        if s.contains("填空") { return .fillBlank }
        if s.contains("简答") || s.contains("问答") { return .shortAnswer }
        return nil
    }

    private static func firstString(in dict: [String: Any], keys: [String]) -> String {
        for key in keys {
            if let s = dict[key] as? String { return s }
            if let n = dict[key] as? NSNumber { return n.stringValue }
        }
        return ""
    }

    // MARK: - Sample Template Generators

    public static var sampleTXT: String {
        """
        1. 以下哪项属于 Apple 官方界面框架？
        A. SwiftUI
        B. React Native
        C. Flutter
        D. Electron
        答案：A
        解析：SwiftUI 是 Apple 提供的声明式原生 UI 框架。

        2. 下列哪些属于题脉支持的离线导入格式？
        A. TXT
        B. XLSX
        C. CSV
        D. JSON
        答案：ABCD

        3. 题脉无需任何广告或登录即可使用全部核心功能。
        答案：正确
        """
    }

    public static var sampleCSV: String {
        """
        题型,题干,A,B,C,D,答案,解析
        单选题,光在真空中的传播速度约为每秒多少万千米？,30,15,3,300,A,光速约为 299792 千米/秒。
        多选题,以下哪些是常见操作系统？,iOS,macOS,Linux,HTML,ABC,HTML 是标记语言。
        判断题,水在标准大气压下的沸点是 100 摄氏度。,,,,,正确,标准大气压下水的沸点为 100℃。
        """
    }

    public static var sampleJSON: String {
        """
        [
          {
            "question": "Swift 语言最早发布于哪一年？",
            "options": ["2012", "2014", "2016", "2018"],
            "answer": "B",
            "note": "Apple 在 WWDC 2014 正式发布 Swift。"
          }
        ]
        """
    }
}

// MARK: - Internal XML Parsers for XLSX & DOCX

private final class SharedStringsXMLParser: NSObject, XMLParserDelegate {
    private var strings: [String] = []
    private var current = ""
    private var insideSI = false
    private var insideT = false

    static func parse(_ data: Data) -> [String] {
        let delegate = SharedStringsXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = stripNS(elementName)
        if name == "si" {
            insideSI = true
            current = ""
        } else if name == "t" && insideSI {
            insideT = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if insideT { current.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = stripNS(elementName)
        if name == "t" {
            insideT = false
        } else if name == "si" {
            strings.append(current)
            insideSI = false
        }
    }
}

private final class WorksheetXMLParser: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private var rows: [[String]] = []
    private var currentRow: [Int: String] = [:]
    private var maxCol = -1
    private var currentCol = 0
    private var currentCellType = ""
    private var insideValue = false
    private var insideInlineT = false
    private var valueBuffer = ""

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    static func parse(_ data: Data, sharedStrings: [String]) -> [[String]] {
        let delegate = WorksheetXMLParser(sharedStrings: sharedStrings)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.rows
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = stripNS(elementName)
        if name == "row" {
            currentRow = [:]
            maxCol = -1
            currentCol = 0
        } else if name == "c" {
            currentCellType = attributeDict["t"] ?? ""
            if let ref = attributeDict["r"], let col = columnIndex(fromCellRef: ref) {
                currentCol = col
            }
            valueBuffer = ""
        } else if name == "v" {
            insideValue = true
            valueBuffer = ""
        } else if name == "t" {
            insideInlineT = true
            valueBuffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if insideValue || insideInlineT {
            valueBuffer.append(string)
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = stripNS(elementName)
        if name == "v" {
            insideValue = false
            let resolved: String
            if currentCellType == "s", let idx = Int(valueBuffer.trimmingCharacters(in: .whitespacesAndNewlines)), idx >= 0, idx < sharedStrings.count {
                resolved = sharedStrings[idx]
            } else {
                resolved = valueBuffer
            }
            currentRow[currentCol] = resolved
            maxCol = max(maxCol, currentCol)
        } else if name == "t" {
            insideInlineT = false
            if currentCellType == "inlineStr" {
                currentRow[currentCol] = (currentRow[currentCol] ?? "") + valueBuffer
                maxCol = max(maxCol, currentCol)
            }
        } else if name == "c" {
            currentCol += 1
        } else if name == "row" {
            if maxCol >= 0 {
                let rowArr = (0...maxCol).map { currentRow[$0] ?? "" }
                if rowArr.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    rows.append(rowArr)
                }
            }
        }
    }

    private func columnIndex(fromCellRef ref: String) -> Int? {
        var col = 0
        var found = false
        for scalar in ref.uppercased().unicodeScalars {
            if scalar.value >= 65 && scalar.value <= 90 {
                col = col * 26 + Int(scalar.value - 64)
                found = true
            } else {
                break
            }
        }
        return found ? col - 1 : nil
    }
}

private final class DocxXMLParser: NSObject, XMLParserDelegate {
    private var paragraphs: [String] = []
    private var currentParagraph = ""
    private var insideT = false

    static func parse(_ data: Data) -> String {
        let delegate = DocxXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.paragraphs.joined(separator: "\n")
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = stripNS(elementName)
        if name == "p" {
            currentParagraph = ""
        } else if name == "t" {
            insideT = true
        } else if name == "tab" {
            currentParagraph.append("\t")
        } else if name == "br" {
            currentParagraph.append("\n")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if insideT { currentParagraph.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = stripNS(elementName)
        if name == "t" {
            insideT = false
        } else if name == "p" {
            paragraphs.append(currentParagraph)
        }
    }
}

private func stripNS(_ name: String) -> String {
    if let colon = name.lastIndex(of: ":") {
        return String(name[name.index(after: colon)...])
    }
    return name
}
