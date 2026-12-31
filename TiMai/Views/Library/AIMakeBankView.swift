import SwiftUI
import UniformTypeIdentifiers

struct AIMakeBankView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    @State private var showPicker = false
    @State private var isProcessing = false
    @State private var statusText = ""
    @State private var errorText: String?
    @State private var bankTitle = ""
    @State private var drafts: [ParsedQuestionDraft] = []

    private var allowedDocTypes: [UTType] {
        var list: [UTType] = [.pdf, .plainText]
        if let docx = UTType(filenameExtension: "docx") { list.append(docx) }
        if let xlsx = UTType(filenameExtension: "xlsx") { list.append(xlsx) }
        return list
    }

    var body: some View {
        NavigationView {
            List {
                if !settings.aiEnabled {
                    Section {
                        EmptyStateCard(
                            systemImage: "key.fill",
                            title: "可选 AI 功能未开启",
                            message: "AI 文档转题库使用你自己的 OpenAI 兼容 API Key（BYOK）。请先前往「设置 → 可选 AI 增强」开启并填写密钥；不开启时题脉保持 100% 纯离线。"
                        )
                    }
                } else {
                    Section("上传非标准文档（PDF / DOCX / XLSX / TXT）") {
                        Button {
                            showPicker = true
                        } label: {
                            Label(isProcessing ? "正在解析…" : "选择文档并智能提取题目", systemImage: "doc.viewfinder")
                        }
                        .disabled(isProcessing)

                        if isProcessing {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(statusText)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        if let err = errorText {
                            Text(err)
                                .font(.caption)
                                .foregroundColor(.red)
                        }
                    }

                    if !drafts.isEmpty {
                        Section("保存题库（已提取 \(drafts.count) 题）") {
                            TextField("输入题库名称", text: $bankTitle)
                            Button("保存为本地题库") {
                                appState.pendingImportDrafts = drafts
                                appState.commitPendingImport(
                                    title: bankTitle.isEmpty ? "AI 提取题库" : bankTitle,
                                    sourceType: .aiGenerated
                                )
                                dismiss()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(bankTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        Section("提取结果预览") {
                            ForEach(drafts) { draft in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        TypeBadge(type: draft.type)
                                        Text(draft.question)
                                            .font(.subheadline)
                                            .lineLimit(2)
                                    }
                                    Text("答案：\(draft.answer)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.green)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("AI 智能导题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showPicker,
                allowedContentTypes: allowedDocTypes,
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    bankTitle = url.deletingPathExtension().lastPathComponent
                    startExtract(url)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func startExtract(_ url: URL) {
        isProcessing = true
        errorText = nil
        drafts = []
        statusText = "正在读取文档内容…"
        Task {
            do {
                let extracted = try await BYOKAIService.extractQuestionsFromDocument(
                    url: url,
                    settings: settings
                ) { msg in
                    Task { @MainActor in self.statusText = msg }
                }
                if extracted.isEmpty {
                    errorText = "未能从文档中识别出题目，请确认文档包含清晰题干和答案。"
                } else {
                    drafts = extracted
                }
            } catch {
                errorText = error.localizedDescription
            }
            isProcessing = false
        }
    }
}
