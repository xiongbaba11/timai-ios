import SwiftUI

struct ExamResultView: View {
    let bankTitle: String
    let questions: [QuestionItem]
    let selections: [String: Set<String>]
    let timeCostSeconds: Int
    let onRetry: () -> Void
    let onExit: () -> Void

    private var correctCount: Int {
        questions.filter { q in
            guard let sel = selections[q.qid] else { return false }
            return q.isUserSelectionCorrect(sel)
        }.count
    }

    private var wrongQuestions: [QuestionItem] {
        questions.filter { q in
            guard let sel = selections[q.qid], !sel.isEmpty else { return true }
            return !q.isUserSelectionCorrect(sel)
        }
    }

    private var accuracy: Int {
        guard !questions.isEmpty else { return 0 }
        return Int(round(Double(correctCount) / Double(questions.count) * 100))
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: accuracy >= 80 ? "trophy.fill" : "chart.bar.fill")
                            .font(.system(size: 46))
                            .foregroundColor(accuracy >= 80 ? .orange : .accentColor)

                        Text("\(accuracy) 分")
                            .font(.largeTitle.monospacedDigit().weight(.bold))

                        Text("答对 \(correctCount) / \(questions.count) 题 · 用时 \(String(format: "%02d:%02d", timeCostSeconds / 60, timeCostSeconds % 60))")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }

                if !wrongQuestions.isEmpty {
                    Section("错题与未答（\(wrongQuestions.count)）") {
                        ForEach(wrongQuestions) { q in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(q.question)
                                    .font(.subheadline.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("正确答案：\(q.formattedAnswerDisplay)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.green)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }

                Section {
                    Button {
                        onRetry()
                    } label: {
                        Label("再来一轮模拟考", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button("返回题库") {
                        onExit()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("考试结算")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: onExit)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
