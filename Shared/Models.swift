import Foundation

public enum QuestionType: Int, Codable, CaseIterable, Identifiable {
    case other = 0
    case singleChoice = 1
    case multiChoice = 2
    case trueFalse = 3
    case fillBlank = 4
    case shortAnswer = 5

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .singleChoice: return "单选题"
        case .multiChoice: return "多选题"
        case .trueFalse: return "判断题"
        case .fillBlank: return "填空题"
        case .shortAnswer: return "简答题"
        case .other: return "其他"
        }
    }

    public var shortName: String {
        switch self {
        case .singleChoice: return "单选"
        case .multiChoice: return "多选"
        case .trueFalse: return "判断"
        case .fillBlank: return "填空"
        case .shortAnswer: return "简答"
        case .other: return "其他"
        }
    }

    public var symbolName: String {
        switch self {
        case .singleChoice: return "circle.inset.filled"
        case .multiChoice: return "checkmark.square"
        case .trueFalse: return "checkmark.diamond"
        case .fillBlank: return "rectangle.and.pencil.and.ellipsis"
        case .shortAnswer: return "text.alignleft"
        case .other: return "doc.text"
        }
    }

    public static func infer(question: String, options: [String], answer: String) -> QuestionType {
        let trimmedAns = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let upperAns = trimmedAns.uppercased()
        let tfTrue: Set<String> = ["对", "正确", "√", "✔", "T", "TRUE", "Y", "YES", "是"]
        let tfFalse: Set<String> = ["错", "错误", "×", "X", "F", "FALSE", "N", "NO", "否"]

        if tfTrue.contains(upperAns) || tfFalse.contains(upperAns) {
            if options.isEmpty || options.count == 2 {
                return .trueFalse
            }
        }

        let letters = upperAns.filter { $0 >= "A" && $0 <= "K" }
        let onlyLettersOrSeparators = !letters.isEmpty && upperAns.allSatisfy { ch in
            (ch >= "A" && ch <= "K") || ch == "," || ch == "，" || ch == "、" || ch == " " || ch == ";" || ch == "；"
        }

        if !options.isEmpty && onlyLettersOrSeparators {
            return letters.count > 1 ? .multiChoice : .singleChoice
        }

        if question.contains("___") || question.contains("（）") || question.contains("()") || question.contains("( )") || question.contains("（  ）") {
            if trimmedAns.count <= 40 && options.isEmpty {
                return .fillBlank
            }
        }

        return options.isEmpty ? .shortAnswer : .singleChoice
    }

    public static func normalizeTrueFalse(_ raw: String) -> String? {
        let upper = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let trueSet: Set<String> = ["对", "正确", "√", "✔", "T", "TRUE", "Y", "YES", "是"]
        let falseSet: Set<String> = ["错", "错误", "×", "X", "F", "FALSE", "N", "NO", "否"]
        if trueSet.contains(upper) { return "正确" }
        if falseSet.contains(upper) { return "错误" }
        return nil
    }
}

public enum BankSourceType: Int, Codable {
    case builtInSample = 0
    case localImport = 1
    case aiGenerated = 2

    public var label: String {
        switch self {
        case .builtInSample: return "示例"
        case .localImport: return "导入"
        case .aiGenerated: return "AI"
        }
    }
}

public enum ExerciseMode: String, Codable, CaseIterable {
    case sequential = "sequential"
    case byType = "byType"
    case mockExam = "mockExam"
    case wrongBook = "wrongBook"
    case favorites = "favorites"

    public var title: String {
        switch self {
        case .sequential: return "顺序练习"
        case .byType: return "题型练习"
        case .mockExam: return "模拟考试"
        case .wrongBook: return "错题本"
        case .favorites: return "收藏夹"
        }
    }
}

public enum ExerciseSortOrder: Int, Codable {
    case sequential = 0
    case random = 1
}

public enum ScanPerfLevel: Int, Codable, CaseIterable, Identifiable {
    case high = 0
    case highMedium = 1
    case medium = 2
    case lowMedium = 3
    case low = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .high: return "高（0.8s）"
        case .highMedium: return "较高（1.2s，默认）"
        case .medium: return "中（1.8s）"
        case .lowMedium: return "较低（2.5s）"
        case .low: return "低（3.5s）"
        }
    }

    public var intervalSeconds: Double {
        switch self {
        case .high: return 0.8
        case .highMedium: return 1.2
        case .medium: return 1.8
        case .lowMedium: return 2.5
        case .low: return 3.5
        }
    }
}

public enum ScreenOutputMode: Int, Codable, CaseIterable, Identifiable {
    case pip = 0
    case notification = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .pip: return "画中画悬浮窗"
        case .notification: return "系统横幅通知"
        }
    }

    public var description: String {
        switch self {
        case .pip: return "在系统悬浮窗中实时展示题干与答案，兼容任意 App 前台使用。"
        case .notification: return "通过本地横幅推送答案，适合不需要常驻小窗的场景。"
        }
    }
}

public struct QuestionBank: Identifiable, Codable, Equatable, Hashable {
    public var id: String { tid }
    public let tid: String
    public var title: String
    public var desc: String
    public var bankType: BankSourceType
    public var questionCount: Int
    public var updatedAt: Date
    public var version: String
    public var sourceInfo: String

    public init(
        tid: String = UUID().uuidString,
        title: String,
        desc: String = "",
        bankType: BankSourceType = .localImport,
        questionCount: Int = 0,
        updatedAt: Date = Date(),
        version: String = "1",
        sourceInfo: String = ""
    ) {
        self.tid = tid
        self.title = title
        self.desc = desc
        self.bankType = bankType
        self.questionCount = questionCount
        self.updatedAt = updatedAt
        self.version = version
        self.sourceInfo = sourceInfo
    }
}

public struct QuestionItem: Identifiable, Codable, Equatable {
    public var id: String { qid }
    public let qid: String
    public var tid: String
    public var question: String
    public var options: [String]
    public var answer: String
    public var type: QuestionType
    public var isWrong: Bool
    public var isFavorite: Bool
    public var note: String
    public var sortOrder: Int

    public init(
        qid: String = UUID().uuidString,
        tid: String,
        question: String,
        options: [String] = [],
        answer: String,
        type: QuestionType? = nil,
        isWrong: Bool = false,
        isFavorite: Bool = false,
        note: String = "",
        sortOrder: Int = 0
    ) {
        self.qid = qid
        self.tid = tid
        self.question = question
        self.options = options
        self.answer = answer
        self.type = type ?? QuestionType.infer(question: question, options: options, answer: answer)
        self.isWrong = isWrong
        self.isFavorite = isFavorite
        self.note = note
        self.sortOrder = sortOrder
    }

    public var explainCacheKey: String { "\(tid):\(qid)" }

    /// Extracts canonical uppercase option letters (e.g. "AC" -> ["A", "C"]).
    public var answerLetters: Set<String> {
        let upper = answer.uppercased()
        if let tf = QuestionType.normalizeTrueFalse(upper), type == .trueFalse {
            return tf == "正确" ? ["A"] : ["B"]
        }
        return Set(upper.filter { $0 >= "A" && $0 <= "K" }.map { String($0) })
    }

    public func isUserSelectionCorrect(_ selectedLetters: Set<String>) -> Bool {
        guard !selectedLetters.isEmpty else { return false }
        return selectedLetters == answerLetters
    }

    /// Formats the answer together with corresponding option text when applicable.
    public var formattedAnswerDisplay: String {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !options.isEmpty else { return trimmed }
        if type == .trueFalse {
            return QuestionType.normalizeTrueFalse(trimmed) ?? trimmed
        }
        let sorted = answerLetters.sorted()
        guard !sorted.isEmpty else { return trimmed }
        let matched = sorted.compactMap { letter -> String? in
            guard let scalar = letter.unicodeScalars.first else { return nil }
            let idx = Int(scalar.value) - Int(UnicodeScalar("A").value)
            guard idx >= 0 && idx < options.count else { return nil }
            return "\(letter). \(options[idx])"
        }
        if matched.isEmpty { return trimmed }
        return "\(sorted.joined())  \(matched.joined(separator: " / "))"
    }
}

public struct ExercisePosition: Codable, Equatable {
    public let key: String
    public let tid: String
    public let mode: ExerciseMode
    public let timuTypes: String
    public let sortMode: ExerciseSortOrder
    public var currentIndex: Int
    public var updatedAt: Date

    public init(
        tid: String,
        mode: ExerciseMode,
        timuTypes: String = "all",
        sortMode: ExerciseSortOrder = .sequential,
        currentIndex: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.key = Self.makeKey(tid: tid, mode: mode, timuTypes: timuTypes, sortMode: sortMode)
        self.tid = tid
        self.mode = mode
        self.timuTypes = timuTypes
        self.sortMode = sortMode
        self.currentIndex = currentIndex
        self.updatedAt = updatedAt
    }

    public static func makeKey(tid: String, mode: ExerciseMode, timuTypes: String, sortMode: ExerciseSortOrder) -> String {
        "\(tid)|\(mode.rawValue)|\(timuTypes)|\(sortMode.rawValue)"
    }
}

public struct ExplanationRecord: Codable, Equatable {
    public let cacheKey: String
    public var explainText: String
    public var createdAt: Date
    public var readAt: Date

    public init(cacheKey: String, explainText: String, createdAt: Date = Date(), readAt: Date = Date()) {
        self.cacheKey = cacheKey
        self.explainText = explainText
        self.createdAt = createdAt
        self.readAt = readAt
    }
}

public struct ScreenAreaConfig: Codable, Equatable {
    public var topRatio: Double
    public var bottomRatio: Double
    public var leftRatio: Double
    public var rightRatio: Double
    public var startId: Int
    public var unitNum: Int
    public var unitHeight: Int

    public init(
        topRatio: Double = 0.12,
        bottomRatio: Double = 0.58,
        leftRatio: Double = 0.03,
        rightRatio: Double = 0.97,
        startId: Int = 1,
        unitNum: Int = 5,
        unitHeight: Int = 10
    ) {
        self.topRatio = min(max(topRatio, 0.0), 0.9)
        self.bottomRatio = min(max(bottomRatio, self.topRatio + 0.08), 1.0)
        self.leftRatio = min(max(leftRatio, 0.0), 0.85)
        self.rightRatio = min(max(rightRatio, self.leftRatio + 0.1), 1.0)
        self.startId = startId
        self.unitNum = unitNum
        self.unitHeight = unitHeight
    }

    public var normalizedRect: CGRect {
        CGRect(x: leftRatio, y: topRatio, width: max(0.08, rightRatio - leftRatio), height: max(0.08, bottomRatio - topRatio))
    }

    public static let `default` = ScreenAreaConfig()
}

public struct PiPStyleConfig: Codable, Equatable {
    public var backgroundHex: String
    public var questionHex: String
    public var answerHex: String
    public var questionMaxLines: Int
    public var answerMaxLines: Int
    public var answerToQuestionFontRatio: Double

    public init(
        backgroundHex: String = "#141824",
        questionHex: String = "#D6DEEB",
        answerHex: String = "#4ADE80",
        questionMaxLines: Int = 3,
        answerMaxLines: Int = 4,
        answerToQuestionFontRatio: Double = 1.25
    ) {
        self.backgroundHex = backgroundHex
        self.questionHex = questionHex
        self.answerHex = answerHex
        self.questionMaxLines = max(1, min(questionMaxLines, 10))
        self.answerMaxLines = max(1, min(answerMaxLines, 12))
        self.answerToQuestionFontRatio = max(0.8, min(answerToQuestionFontRatio, 2.2))
    }

    public static let `default` = PiPStyleConfig()
}

public struct SearchMatch: Identifiable, Equatable {
    public var id: String { item.qid }
    public let item: QuestionItem
    public let bankTitle: String
    public let score: Double

    public init(item: QuestionItem, bankTitle: String, score: Double) {
        self.item = item
        self.bankTitle = bankTitle
        self.score = score
    }
}

public struct BankTypeStats: Equatable {
    public var total: Int = 0
    public var wrongCount: Int = 0
    public var favoriteCount: Int = 0
    public var countsByType: [QuestionType: Int] = [:]
}

public struct QuickSearchPayload: Codable {
    public let query: String
    public let answerSummary: String
    public let timestamp: TimeInterval

    public init(query: String, answerSummary: String, timestamp: TimeInterval = Date().timeIntervalSince1970) {
        self.query = query
        self.answerSummary = answerSummary
        self.timestamp = timestamp
    }
}

public struct BackupArchive: Codable {
    public let formatVersion: Int
    public let appName: String
    public let exportedAt: Date
    public let banks: [BackupBankEntry]

    public init(formatVersion: Int = 1, appName: String = "TiMai", exportedAt: Date = Date(), banks: [BackupBankEntry]) {
        self.formatVersion = formatVersion
        self.appName = appName
        self.exportedAt = exportedAt
        self.banks = banks
    }
}

public struct BackupBankEntry: Codable {
    public let bank: QuestionBank
    public let questions: [QuestionItem]
    public let explanations: [ExplanationRecord]
}

public struct ParsedQuestionDraft: Identifiable, Equatable {
    public let id: UUID
    public var question: String
    public var options: [String]
    public var answer: String
    public var type: QuestionType
    public var note: String

    public init(
        id: UUID = UUID(),
        question: String,
        options: [String] = [],
        answer: String,
        type: QuestionType? = nil,
        note: String = ""
    ) {
        self.id = id
        self.question = question
        self.options = options
        self.answer = answer
        self.type = type ?? QuestionType.infer(question: question, options: options, answer: answer)
        self.note = note
    }
}
