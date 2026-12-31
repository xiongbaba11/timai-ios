import SwiftUI

struct QuestionEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    let bank: QuestionBank
    let existing: QuestionItem?
    let onSaved: (QuestionItem) -> Void

    @State private var questionText = ""
    @State private var type: QuestionType = .singleChoice
    @State private var optionsText = ""
    @State private var answerText = ""
    @State private var noteText = ""

    var body: some View {
        NavigationView {
            Form {
                Section("题型与题干") {
                    Picker("题型", selection: $type) {
                        ForEach(QuestionType.allCases) { t in
                            Text(t.displayName).tag(t)
                        }
                    }
                    TextEditor(text: $questionText)
                        .frame(minHeight: 90)
                }

                if type == .singleChoice || type == .multiChoice || type == .trueFalse {
                    Section {
                        TextEditor(text: $optionsText)
                            .frame(minHeight: 90)
                    } header: {
                        Text("选项（每行一个，如不写 A./B. 会自动编号）")
                    }
                }

                Section("参考答案") {
                    TextField(type == .trueFalse ? "填写 正确 或 错误" : "如 A、ACD 或文本答案", text: $answerText)
                }

                Section("解析 / 备注（可选）") {
                    TextEditor(text: $noteText)
                        .frame(minHeight: 70)
                }
            }
            .navigationTitle(existing == nil ? "新增题目" : "编辑 / 纠错")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        save()
                    }
                    .disabled(questionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let e = existing {
                    questionText = e.question
                    type = e.type
                    optionsText = e.options.joined(separator: "\n")
                    answerText = e.answer
                    noteText = e.note
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func save() {
        let parsedOptions: [String]
        if type == .trueFalse {
            parsedOptions = ["正确", "错误"]
        } else if type == .singleChoice || type == .multiChoice {
            parsedOptions = optionsText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            parsedOptions = []
        }

        let item = QuestionItem(
            qid: existing?.qid ?? "\(bank.tid)-\(UUID().uuidString.prefix(8))",
            tid: bank.tid,
            question: questionText.trimmingCharacters(in: .whitespacesAndNewlines),
            options: parsedOptions,
            answer: answerText.trimmingCharacters(in: .whitespacesAndNewlines),
            type: type,
            isWrong: existing?.isWrong ?? false,
            isFavorite: existing?.isFavorite ?? false,
            note: noteText.trimmingCharacters(in: .whitespacesAndNewlines),
            sortOrder: existing?.sortOrder ?? appState.database.fetchQuestions(tid: bank.tid).count
        )
        appState.database.upsertQuestion(item)
        appState.showToast("已保存题目")
        onSaved(item)
        dismiss()
    }
}
