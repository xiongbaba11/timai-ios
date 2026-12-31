import SwiftUI
import UniformTypeIdentifiers

struct LibraryTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    @State private var showFileImporter = false
    @State private var showNewBankAlert = false
    @State private var showNewBankSheet = false
    @State private var showHelpSheet = false
    @State private var showAIMakeSheet = false
    @State private var newBankTitle = ""
    @State private var newBankDesc = ""

    private var allowedTypes: [UTType] {
        var types: [UTType] = [.plainText, .json, .commaSeparatedText]
        if let xlsx = UTType(filenameExtension: "xlsx") { types.append(xlsx) }
        if let docx = UTType(filenameExtension: "docx") { types.append(docx) }
        if let tsv = UTType(filenameExtension: "tsv") { types.append(tsv) }
        if let bak = UTType(filenameExtension: AppGroupConstants.backupFileExtension) { types.append(bak) }
        types.append(.data)
        return types
    }

    var body: some View {
        NavigationView {
            List {
                if appState.banks.isEmpty {
                    EmptyStateCard(
                        systemImage: "tray",
                        title: "暂无本地题库",
                        message: "支持从「文件」或微信/QQ「用其他应用打开」导入 TXT、XLSX、CSV、JSON、DOCX 题库。",
                        actionTitle: "导入文件"
                    ) {
                        showFileImporter = true
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(appState.banks) { bank in
                            NavigationLink {
                                BankDetailView(bank: bank)
                            } label: {
                                BankRowView(
                                    bank: bank,
                                    isSelectedInScope: settings.selectedBankIDs.contains(bank.tid)
                                )
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    appState.database.deleteBank(tid: bank.tid)
                                    appState.reloadAllData()
                                    appState.showToast("已删除「\(bank.title)」")
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        Text("共 \(appState.banks.count) 个题库 · \(appState.totalIndexedQuestions) 道题目")
                    }
                }

                Section("导入与工具") {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("从「文件」导入题库", systemImage: "doc.badge.plus")
                    }

                    Button {
                        showAIMakeSheet = true
                    } label: {
                        HStack {
                            Label("AI 智能导题（可选）", systemImage: "sparkles")
                            Spacer()
                            Text(settings.aiEnabled ? "已开启" : "未开启")
                                .font(.caption)
                                .foregroundColor(settings.aiEnabled ? .green : .secondary)
                        }
                    }

                    Button {
                        showHelpSheet = true
                    } label: {
                        Label("格式说明与示例模板", systemImage: "questionmark.circle")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("题库")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("导入题库文件", systemImage: "doc.badge.plus")
                        }
                        Button {
                            newBankTitle = ""
                            newBankDesc = ""
                            showNewBankSheet = true
                        } label: {
                            Label("新建空白题库", systemImage: "folder.badge.plus")
                        }
                        Button {
                            showAIMakeSheet = true
                        } label: {
                            Label("AI 文档转题库", systemImage: "sparkles")
                        }
                        Divider()
                        Button {
                            showHelpSheet = true
                        } label: {
                            Label("格式说明与模板", systemImage: "doc.plaintext")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加题库")
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: allowedTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        appState.handleIncomingURL(first)
                    }
                case .failure(let error):
                    appState.showToast("选择文件失败：\(error.localizedDescription)", isError: true)
                }
            }
            .sheet(isPresented: $showNewBankSheet) {
                NavigationView {
                    Form {
                        Section("基本信息") {
                            TextField("题库名称", text: $newBankTitle)
                            TextField("备注说明（可选）", text: $newBankDesc)
                        }
                    }
                    .navigationTitle("新建题库")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showNewBankSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("创建") {
                                let clean = newBankTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !clean.isEmpty else { return }
                                let bank = QuestionBank(title: clean, desc: newBankDesc, bankType: .localImport, questionCount: 0)
                                appState.database.saveBank(bank, questions: [])
                                appState.reloadAllData()
                                appState.showToast("已创建「\(clean)」")
                                showNewBankSheet = false
                            }
                            .disabled(newBankTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .navigationViewStyle(.stack)
            }
            .sheet(isPresented: $showHelpSheet) {
                ImportHelpView()
            }
            .sheet(isPresented: $showAIMakeSheet) {
                AIMakeBankView()
                    .environmentObject(appState)
                    .environmentObject(settings)
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct BankRowView: View {
    let bank: QuestionBank
    let isSelectedInScope: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.title3)
                .foregroundColor(.accentColor)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(bank.title)
                        .font(.body.weight(.medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if isSelectedInScope {
                        Text("已选")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                }
                Text("\(bank.questionCount) 题 · \(bank.bankType.label) · \(AppState.shortDateString(bank.updatedAt))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private var iconName: String {
        switch bank.bankType {
        case .builtInSample: return "sparkles.rectangle.stack"
        case .aiGenerated: return "wand.and.stars"
        case .localImport: return "doc.text.fill"
        }
    }
}
