import Intents
import Foundation
import Network

final class IntentHandler: INExtension {
    override func handler(for intent: INIntent) -> Any {
        if intent is SearchQuestionIntent {
            return SearchQuestionIntentHandler()
        }
        return self
    }
}

final class SearchQuestionIntentHandler: NSObject, SearchQuestionIntentHandling {
    func resolveImage(for intent: SearchQuestionIntent, with completion: @escaping (INFileResolutionResult) -> Void) {
        if let file = intent.image {
            completion(.success(with: file))
        } else {
            completion(.notRequired())
        }
    }

    func resolveQuestionText(for intent: SearchQuestionIntent, with completion: @escaping (INStringResolutionResult) -> Void) {
        if let text = intent.questionText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            completion(.success(with: text))
        } else {
            completion(.notRequired())
        }
    }

    func handle(intent: SearchQuestionIntent, completion: @escaping (SearchQuestionIntentResponse) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let queryText = self.extractQueryText(from: intent)
            guard queryText.count >= 2 else {
                completion(.failure(error: "未获取到有效的题目文字或截图内容"))
                return
            }

            let settings = SettingsStore()
            let db = TiMaiDatabase(url: AppGroupConstants.databaseURL, readOnly: true)
            let banks = db.fetchBanks()
            guard !banks.isEmpty else {
                completion(.failure(error: "本地尚无题库，请先打开「题脉」导入题库"))
                return
            }

            let questions = db.fetchQuestions()
            let engine = SearchEngine()
            engine.rebuild(banks: banks, questions: questions)

            let allowed = settings.selectedBankIDs.isEmpty ? nil : settings.selectedBankIDs
            let matches = engine.search(query: queryText, allowedBankIDs: allowed, topN: min(settings.scanResultCount, 3))

            let answerSummary: String
            let displayQuery: String
            if let first = matches.first {
                displayQuery = first.item.question
                if matches.count == 1 {
                    answerSummary = "【\(first.bankTitle)】\n题目：\(first.item.question)\n答案：\(first.item.formattedAnswerDisplay)"
                } else {
                    answerSummary = matches.enumerated().map { idx, m in
                        "\(idx + 1). [\(Int(round(m.score * 100)))%] \(m.item.question)\n   答案：\(m.item.formattedAnswerDisplay)"
                    }.joined(separator: "\n\n")
                }
            } else {
                displayQuery = queryText
                answerSummary = "未在当前题库范围中匹配到题目（识别文字：\(queryText)）"
            }

            // Mirror result to App Group & live PiP listener if active
            settings.recordQuickResult(question: displayQuery, answer: answerSummary)
            AppGroupConstants.postDarwinNotification(AppGroupConstants.darwinQuickResultReady)
            self.sendBestEffortToMainApp(query: displayQuery, answer: answerSummary)

            completion(.success(answer: answerSummary))
        }
    }

    private func extractQueryText(from intent: SearchQuestionIntent) -> String {
        if let raw = intent.questionText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw
        }
        if let imgFile = intent.image {
            let imageData: Data?
            if let url = imgFile.fileURL {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                imageData = try? Data(contentsOf: url)
            } else {
                imageData = imgFile.data
            }
            if let data = imageData,
               let ocr = try? VisionOCRService.recognizeText(imageData: data, maxDimension: 1200, accurate: true, usesCPUOnly: true) {
                return ocr.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    private func sendBestEffortToMainApp(query: String, answer: String) {
        let payload = QuickSearchPayload(query: query, answerSummary: answer)
        guard let data = try? JSONEncoder().encode(payload),
              let port = NWEndpoint.Port(rawValue: AppGroupConstants.localSocketPort) else { return }
        let packet = SocketFrameProtocol.encode(type: .quickResultJSON, payload: data)
        let queue = DispatchQueue(label: "io.xiongbaba.timai.intent.ipc")
        let conn = NWConnection(host: NWEndpoint.Host(AppGroupConstants.localSocketHost), port: port, using: .tcp)
        conn.stateUpdateHandler = { state in
            if case .ready = state {
                conn.send(content: packet, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            } else if case .failed = state {
                conn.cancel()
            }
        }
        conn.start(queue: queue)
    }
}
