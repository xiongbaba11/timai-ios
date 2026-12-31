import SwiftUI

struct QuestionBrowserView: View {
    @EnvironmentObject private var appState: AppState
    let bank: QuestionBank

    @State private var questions: [QuestionItem] = []
    @State private var filterText = ""
    @State private var editingItem: QuestionItem?
    @State private var showAddSheet = false

    private var filtered: [QuestionItem] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return questions }
        return questions.filter {
            $0.question.localizedCaseInsensitiveContains(q) ||
            $0.answer.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
            if filtered.isEmpty {
                EmptyStateCard(
                    systemImage: "doc.text",
                    title: "暂无题目",
                    message: "点击右上角「+」手动添加题目。"
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(filtered) { item in
                    Button {
                        editingItem = item
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                TypeBadge(type: item.type)
                                if item.isFavorite {
                                    Image(systemName: "star.fill")
                                        .font(.caption2)
                                        .foregroundColor(.orange)
                                }
                                if item.isWrong {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundColor(.red)
                                }
                                Spacer()
                                Text("#\(item.sortOrder + 1)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                            Text(item.question)
                                .font(.subheadline)
                                .foregroundColor(.primary)
                                .lineLimit(2)
                            Text("答案：\(item.answer)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.green)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 3)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            appState.database.deleteQuestion(qid: item.qid, tid: bank.tid)
                            load()
                            appState.reloadAllData()
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("全部题目（\(questions.count)）")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filterText, prompt: "筛选题干或答案")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .onAppear { load() }
        .sheet(item: $editingItem) { item in
            QuestionEditorView(bank: bank, existing: item) { _ in
                load()
                appState.reloadAllData()
            }
        }
        .sheet(isPresented: $showAddSheet) {
            QuestionEditorView(bank: bank, existing: nil) { _ in
                load()
                appState.reloadAllData()
            }
        }
    }

    private func load() {
        questions = appState.database.fetchQuestions(tid: bank.tid)
    }
}
