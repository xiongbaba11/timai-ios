import Foundation
import Combine

public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()
    private let defaults: UserDefaults

    @Published public var examQuestionCount: Int {
        didSet { defaults.set(max(5, min(examQuestionCount, 200)), forKey: AppGroupConstants.DefaultsKey.examQuestionCount) }
    }
    @Published public var scanResultCount: Int {
        didSet { defaults.set(max(1, min(scanResultCount, 10)), forKey: AppGroupConstants.DefaultsKey.scanResultCount) }
    }
    @Published public var perfLevel: ScanPerfLevel {
        didSet { defaults.set(perfLevel.rawValue, forKey: AppGroupConstants.DefaultsKey.perfLevel) }
    }
    @Published public var outputMode: ScreenOutputMode {
        didSet { defaults.set(outputMode.rawValue, forKey: AppGroupConstants.DefaultsKey.outputMode) }
    }
    @Published public var selectedBankIDs: Set<String> {
        didSet { defaults.set(Array(selectedBankIDs), forKey: AppGroupConstants.DefaultsKey.selectedBankIDs) }
    }
    @Published public var autoShowAnswerInPractice: Bool {
        didSet { defaults.set(autoShowAnswerInPractice, forKey: AppGroupConstants.DefaultsKey.autoShowAnswerInPractice) }
    }
    @Published public var cameraLockEnabled: Bool {
        didSet { defaults.set(cameraLockEnabled, forKey: AppGroupConstants.DefaultsKey.cameraLockEnabled) }
    }

    // PiP style
    @Published public var pipStyle: PiPStyleConfig {
        didSet {
            defaults.set(pipStyle.backgroundHex, forKey: AppGroupConstants.DefaultsKey.pipBackgroundHex)
            defaults.set(pipStyle.questionHex, forKey: AppGroupConstants.DefaultsKey.pipQuestionHex)
            defaults.set(pipStyle.answerHex, forKey: AppGroupConstants.DefaultsKey.pipAnswerHex)
            defaults.set(pipStyle.questionMaxLines, forKey: AppGroupConstants.DefaultsKey.pipQuestionMaxLines)
            defaults.set(pipStyle.answerMaxLines, forKey: AppGroupConstants.DefaultsKey.pipAnswerMaxLines)
            defaults.set(pipStyle.answerToQuestionFontRatio, forKey: AppGroupConstants.DefaultsKey.pipAnswerFontRatio)
        }
    }

    // Optional BYOK AI (disabled by default)
    @Published public var aiEnabled: Bool {
        didSet { defaults.set(aiEnabled, forKey: AppGroupConstants.DefaultsKey.aiEnabled) }
    }
    @Published public var aiBaseURL: String {
        didSet { defaults.set(aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: AppGroupConstants.DefaultsKey.aiBaseURL) }
    }
    @Published public var aiModel: String {
        didSet { defaults.set(aiModel.trimmingCharacters(in: .whitespacesAndNewlines), forKey: AppGroupConstants.DefaultsKey.aiModel) }
    }

    public init(defaults: UserDefaults = AppGroupConstants.sharedDefaults) {
        self.defaults = defaults
        let rawExam = defaults.integer(forKey: AppGroupConstants.DefaultsKey.examQuestionCount)
        self.examQuestionCount = rawExam > 0 ? rawExam : 30

        let rawScanCount = defaults.integer(forKey: AppGroupConstants.DefaultsKey.scanResultCount)
        self.scanResultCount = rawScanCount > 0 ? rawScanCount : 5

        let rawPerf = defaults.object(forKey: AppGroupConstants.DefaultsKey.perfLevel) as? Int
        self.perfLevel = rawPerf.flatMap(ScanPerfLevel.init(rawValue:)) ?? .highMedium

        let rawOutput = defaults.object(forKey: AppGroupConstants.DefaultsKey.outputMode) as? Int
        self.outputMode = rawOutput.flatMap(ScreenOutputMode.init(rawValue:)) ?? .pip

        let rawIDs = defaults.stringArray(forKey: AppGroupConstants.DefaultsKey.selectedBankIDs) ?? []
        self.selectedBankIDs = Set(rawIDs)

        self.autoShowAnswerInPractice = defaults.bool(forKey: AppGroupConstants.DefaultsKey.autoShowAnswerInPractice)
        self.cameraLockEnabled = defaults.bool(forKey: AppGroupConstants.DefaultsKey.cameraLockEnabled)

        let bg = defaults.string(forKey: AppGroupConstants.DefaultsKey.pipBackgroundHex) ?? PiPStyleConfig.default.backgroundHex
        let qHex = defaults.string(forKey: AppGroupConstants.DefaultsKey.pipQuestionHex) ?? PiPStyleConfig.default.questionHex
        let aHex = defaults.string(forKey: AppGroupConstants.DefaultsKey.pipAnswerHex) ?? PiPStyleConfig.default.answerHex
        let qLines = defaults.object(forKey: AppGroupConstants.DefaultsKey.pipQuestionMaxLines) as? Int ?? PiPStyleConfig.default.questionMaxLines
        let aLines = defaults.object(forKey: AppGroupConstants.DefaultsKey.pipAnswerMaxLines) as? Int ?? PiPStyleConfig.default.answerMaxLines
        let ratio = defaults.object(forKey: AppGroupConstants.DefaultsKey.pipAnswerFontRatio) as? Double ?? PiPStyleConfig.default.answerToQuestionFontRatio
        self.pipStyle = PiPStyleConfig(
            backgroundHex: bg,
            questionHex: qHex,
            answerHex: aHex,
            questionMaxLines: qLines,
            answerMaxLines: aLines,
            answerToQuestionFontRatio: ratio
        )

        self.aiEnabled = defaults.bool(forKey: AppGroupConstants.DefaultsKey.aiEnabled)
        self.aiBaseURL = defaults.string(forKey: AppGroupConstants.DefaultsKey.aiBaseURL) ?? "https://api.openai.com/v1"
        self.aiModel = defaults.string(forKey: AppGroupConstants.DefaultsKey.aiModel) ?? "gpt-4o-mini"
    }

    public func resetPiPStyle() {
        pipStyle = .default
    }

    public func recordQuickResult(question: String, answer: String) {
        defaults.set(question, forKey: AppGroupConstants.DefaultsKey.latestQuickQuestion)
        defaults.set(answer, forKey: AppGroupConstants.DefaultsKey.latestQuickAnswer)
        defaults.set(Date().timeIntervalSince1970, forKey: AppGroupConstants.DefaultsKey.latestQuickTimestamp)
    }

    public func readQuickResult() -> QuickSearchPayload? {
        guard let q = defaults.string(forKey: AppGroupConstants.DefaultsKey.latestQuickQuestion),
              let a = defaults.string(forKey: AppGroupConstants.DefaultsKey.latestQuickAnswer) else {
            return nil
        }
        let ts = defaults.double(forKey: AppGroupConstants.DefaultsKey.latestQuickTimestamp)
        return QuickSearchPayload(query: q, answerSummary: a, timestamp: ts)
    }
}
