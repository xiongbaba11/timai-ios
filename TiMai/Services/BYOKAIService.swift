import Foundation
import PDFKit

public enum BYOKAIError: LocalizedError {
    case disabled
    case missingAPIKey
    case invalidEndpoint
    case httpError(Int, String)
    case emptyResponse
    case unreadableDocument

    public var errorDescription: String? {
        switch self {
        case .disabled: return "请在「设置 - 可选 AI 增强」中开启 AI 功能。"
        case .missingAPIKey: return "尚未填写 API Key，请在设置中配置。"
        case .invalidEndpoint: return "API Base URL 格式不正确。"
        case .httpError(let code, let msg): return "请求失败（HTTP \(code)）：\(msg)"
        case .emptyResponse: return "模型未返回有效内容。"
        case .unreadableDocument: return "未能从文档中提取到可用文本。"
        }
    }
}

/// Optional Bring-Your-Own-Key OpenAI-compatible client.
/// Never sends any network request unless the user explicitly enables AI in Settings.
public enum BYOKAIService {
    public static func explainQuestion(item: QuestionItem, settings: SettingsStore) async throws -> String {
        guard settings.aiEnabled else { throw BYOKAIError.disabled }
        let optionsText = item.options.enumerated().map { idx, opt in
            let scalar = UnicodeScalar(65 + idx)!
            return "\(scalar). \(opt)"
        }.joined(separator: "\n")

        let prompt = """
        请用简洁清晰的中文给出以下题目的正确答案与解题思路（分「【考点】」「【解析】」「【易错点】」三小段，总字数控制在 280 字以内）：

        题目：\(item.question)
        \(optionsText.isEmpty ? "" : "选项：\n\(optionsText)\n")参考答案：\(item.answer)
        """
        return try await chatCompletion(
            systemPrompt: "你是严谨耐心的学科辅导老师，只输出准确简洁的解题分析。",
            userPrompt: prompt,
            settings: settings,
            temperature: 0.2
        )
    }

    public static func testConnection(settings: SettingsStore) async throws -> String {
        guard settings.aiEnabled else { throw BYOKAIError.disabled }
        return try await chatCompletion(
            systemPrompt: "你是一个连接测试助手。",
            userPrompt: "请仅回复：连接成功",
            settings: settings,
            temperature: 0.0
        )
    }

    public static func extractQuestionsFromDocument(
        url: URL,
        settings: SettingsStore,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> [ParsedQuestionDraft] {
        guard settings.aiEnabled else { throw BYOKAIError.disabled }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let rawText = try extractText(from: url)
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BYOKAIError.unreadableDocument
        }

        let chunks = splitIntoChunks(rawText, maxChars: 3500)
        var allDrafts: [ParsedQuestionDraft] = []
        let limitedChunks = Array(chunks.prefix(12))

        for (idx, chunk) in limitedChunks.enumerated() {
            onProgress("正在智能整理第 \(idx + 1) / \(limitedChunks.count) 段...")
            let prompt = """
            请从下面文档片段中提取所有完整试题，并严格只输出 JSON 数组（不要 markdown 代码块，不要解释文字）。
            每个对象字段：
            - "question": string（题干，去掉题号）
            - "options": string[]（选项文本数组，去掉 A./B. 前缀；判断题或无选项题给空数组）
            - "answer": string（单选如 "A"，多选如 "ACD"，判断填 "正确" 或 "错误"，填空/简答填文本）
            - "note": string（解析，无则为空字符串）

            文档片段：
            \(chunk)
            """
            let reply = try await chatCompletion(
                systemPrompt: "你是专业的试题结构化提取器，只输出合法 JSON 数组。",
                userPrompt: prompt,
                settings: settings,
                temperature: 0.1
            )
            if let data = extractJSONArrayData(from: reply) {
                allDrafts.append(contentsOf: QuestionImportParser.parseJSON(data))
            }
        }
        return allDrafts
    }

    private static func extractText(from url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            guard let doc = PDFDocument(url: url) else { throw BYOKAIError.unreadableDocument }
            var pages: [String] = []
            let count = min(doc.pageCount, 80)
            for i in 0..<count {
                if let pageText = doc.page(at: i)?.string, !pageText.isEmpty {
                    pages.append(pageText)
                }
            }
            return pages.joined(separator: "\n")
        case "docx":
            let data = try Data(contentsOf: url)
            return try QuestionImportParser.extractDOCXText(data)
        case "xlsx":
            let data = try Data(contentsOf: url)
            let rows = try QuestionImportParser.parseXLSXRows(data)
            return rows.map { $0.joined(separator: " | ") }.joined(separator: "\n")
        default:
            let data = try Data(contentsOf: url)
            return QuestionImportParser.decodeTextAuto(data)
        }
    }

    private static func splitIntoChunks(_ text: String, maxChars: Int) -> [String] {
        var chunks: [String] = []
        var buffer = ""
        for line in text.components(separatedBy: .newlines) {
            if buffer.count + line.count + 1 > maxChars && !buffer.isEmpty {
                chunks.append(buffer)
                buffer = line
            } else {
                buffer.append(buffer.isEmpty ? line : "\n\(line)")
            }
        }
        if !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chunks.append(buffer)
        }
        return chunks
    }

    private static func extractJSONArrayData(from text: String) -> Data? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = cleaned.firstIndex(of: "["), let end = cleaned.lastIndex(of: "]"), start < end {
            cleaned = String(cleaned[start...end])
        }
        return cleaned.data(using: .utf8)
    }

    private static func chatCompletion(
        systemPrompt: String,
        userPrompt: String,
        settings: SettingsStore,
        temperature: Double
    ) async throws -> String {
        let apiKey = KeychainStore.load(account: KeychainStore.aiAPIKeyAccount)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw BYOKAIError.missingAPIKey }

        var base = settings.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let urlStr = base.hasSuffix("/chat/completions") ? base : "\(base)/chat/completions"
        guard let url = URL(string: urlStr) else { throw BYOKAIError.invalidEndpoint }

        let body: [String: Any] = [
            "model": settings.aiModel.isEmpty ? "gpt-4o-mini" : settings.aiModel,
            "temperature": temperature,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]

        var req = URLRequest(url: url, timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw BYOKAIError.httpError(http.statusCode, String(msg.prefix(160)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw BYOKAIError.emptyResponse
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
