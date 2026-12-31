import SwiftUI

struct BankDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    let bank: QuestionBank
    @State private var stats = BankTypeStats()
    @State private var showClearDialog = false
    @State private var showDeleteAlert = false
    @State private var showShareSheet = false
    @State private var shareURL: URL?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(bank.title)
                            .font(.title3.weight(.bold))
                        Spacer()
                        Text(bank.bankType.label)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    if !bank.desc.isEmpty {
                        Text(bank.desc)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    HStack(spacing: 16) {
                        StatPill(label: "总题数", value: "\(stats.total)", tint: .blue)
                        StatPill(label: "错题", value: "\(stats.wrongCount)", tint: .red)
                        StatPill(label: "收藏", value: "\(stats.favoriteCount)", tint: .orange)
                    }
                    .padding(.top, 4)
                }
                .padding(.vertical, 6)
            }

            Section("开始刷题") {
                NavigationLink {
                    ExerciseView(bank: bank, mode: .sequential, typeFilter: nil)
                } label: {
                    Label("顺序练习", systemImage: "list.number")
                }
                .disabled(stats.total == 0)

                NavigationLink {
                    ExerciseView(bank: bank, mode: .mockExam, typeFilter: nil)
                } label: {
                    HStack {
                        Label("模拟考试", systemImage: "timer")
                        Spacer()
                        Text("每轮 \(min(settings.examQuestionCount, max(1, stats.total))) 题")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .disabled(stats.total == 0)

                NavigationLink {
                    ExerciseView(bank: bank, mode: .wrongBook, typeFilter: nil)
                } label: {
                    HStack {
                        Label("错题本", systemImage: "xmark.circle")
                            .foregroundColor(stats.wrongCount > 0 ? .red : .primary)
                        Spacer()
                        Text("\(stats.wrongCount)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
                .disabled(stats.wrongCount == 0)

                NavigationLink {
                    ExerciseView(bank: bank, mode: .favorites, typeFilter: nil)
                } label: {
                    HStack {
                        Label("收藏夹", systemImage: "star")
                            .foregroundColor(stats.favoriteCount > 0 ? .orange : .primary)
                        Spacer()
                        Text("\(stats.favoriteCount)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
                .disabled(stats.favoriteCount == 0)
            }

            let availableTypes = QuestionType.allCases.filter { (stats.countsByType[$0] ?? 0) > 0 }
            if !availableTypes.isEmpty {
                Section("按题型专项练习") {
                    ForEach(availableTypes) { qType in
                        NavigationLink {
                            ExerciseView(bank: bank, mode: .byType, typeFilter: qType)
                        } label: {
                            HStack {
                                Label(qType.displayName, systemImage: qType.symbolName)
                                Spacer()
                                Text("\(stats.countsByType[qType] ?? 0) 题")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }

            Section("题目管理与分享") {
                NavigationLink {
                    QuestionBrowserView(bank: bank)
                } label: {
                    Label("浏览与编辑题目", systemImage: "square.and.pencil")
                }

                Button {
                    exportBankAsJSON()
                } label: {
                    Label("导出分享题库（JSON）", systemImage: "square.and.arrow.up")
                }
                .disabled(stats.total == 0)

                Button {
                    showClearDialog = true
                } label: {
                    Label("清空练习记录", systemImage: "arrow.counterclockwise")
                }

                Button(role: .destructive) {
                    showDeleteAlert = true
                } label: {
                    Label("删除本地题库", systemImage: "trash")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("题库详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refreshStats()
        }
        .confirmationDialog("选择要清空的内容", isPresented: $showClearDialog, titleVisibility: .visible) {
            Button("重置顺序/题型练习进度") {
                appState.database.clearPositions(tid: bank.tid)
                appState.showToast("已重置练习进度")
            }
            Button("清空错题本", role: .destructive) {
                appState.database.clearWrongBook(tid: bank.tid)
                refreshStats()
                appState.showToast("已清空错题本")
            }
            Button("清空收藏夹", role: .destructive) {
                appState.database.clearFavorites(tid: bank.tid)
                refreshStats()
                appState.showToast("已清空收藏夹")
            }
            Button("取消", role: .cancel) {}
        }
        .alert("确认删除该题库？", isPresented: $showDeleteAlert) {
            Button("删除", role: .destructive) {
                appState.database.deleteBank(tid: bank.tid)
                appState.reloadAllData()
                appState.showToast("已删除「\(bank.title)」")
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本地所有题目、错题、收藏和练习进度将被永久删除。")
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = shareURL {
                ShareSheet(items: [url])
            }
        }
    }

    private func refreshStats() {
        stats = appState.database.fetchStats(tid: bank.tid)
    }

    private func exportBankAsJSON() {
        let questions = appState.database.fetchQuestions(tid: bank.tid)
        let exportItems: [[String: Any]] = questions.map {
            [
                "question": $0.question,
                "options": $0.options,
                "answer": $0.answer,
                "note": $0.note
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: exportItems, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        let safeName = bank.title.replacingOccurrences(of: "/", with: "_")
        if let url = TempFileExporter.writeTempData(name: "\(safeName).json", data: data) {
            shareURL = url
            showShareSheet = true
        }
    }
}

private struct StatPill: View {
    let label: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundColor(tint)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
