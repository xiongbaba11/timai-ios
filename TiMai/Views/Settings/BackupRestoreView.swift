import SwiftUI
import UniformTypeIdentifiers

struct BackupRestoreView: View {
    @EnvironmentObject private var appState: AppState

    @State private var selectedIDs: Set<String> = []
    @State private var showShareSheet = false
    @State private var exportURL: URL?
    @State private var showFileImporter = false

    private var backupTypes: [UTType] {
        var list: [UTType] = [.json, .data]
        if let bak = UTType(filenameExtension: AppGroupConstants.backupFileExtension) {
            list.insert(bak, at: 0)
        }
        return list
    }

    var body: some View {
        List {
            Section {
                if appState.banks.isEmpty {
                    Text("当前没有可备份的本地题库。")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(appState.banks) { bank in
                        Button {
                            if selectedIDs.contains(bank.tid) {
                                selectedIDs.remove(bank.tid)
                            } else {
                                selectedIDs.insert(bank.tid)
                            }
                            Haptics.light()
                        } label: {
                            HStack {
                                Image(systemName: selectedIDs.contains(bank.tid) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(selectedIDs.contains(bank.tid) ? .accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bank.title)
                                        .foregroundColor(.primary)
                                    Text("\(bank.questionCount) 题 · 含错题/收藏/解析缓存")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("选择要备份的题库")
                    Spacer()
                    if !appState.banks.isEmpty {
                        Button(selectedIDs.count == appState.banks.count ? "全不选" : "全选") {
                            if selectedIDs.count == appState.banks.count {
                                selectedIDs.removeAll()
                            } else {
                                selectedIDs = Set(appState.banks.map(\.tid))
                            }
                        }
                        .font(.caption)
                    }
                }
            } footer: {
                Text("导出为本地 .timaibak 文件，可保存到「文件」App、iCloud Drive 或发送给自己的其他设备，不依赖任何第三方服务器。")
            }

            Section {
                Button {
                    exportBackup()
                } label: {
                    Label("导出备份文件（已选 \(selectedIDs.count) 个）", systemImage: "square.and.arrow.up")
                }
                .disabled(selectedIDs.isEmpty)

                Button {
                    showFileImporter = true
                } label: {
                    Label("从 .timaibak 恢复备份", systemImage: "square.and.arrow.down")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            selectedIDs = Set(appState.banks.map(\.tid))
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = exportURL {
                ShareSheet(items: [url])
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: backupTypes,
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let first = urls.first {
                appState.handleIncomingURL(first)
            }
        }
    }

    private func exportBackup() {
        let archive = appState.database.exportBackup(bankIDs: selectedIDs)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(archive) else {
            appState.showToast("生成备份失败", isError: true)
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmm"
        let fileName = "TiMai_Backup_\(formatter.string(from: Date())).\(AppGroupConstants.backupFileExtension)"
        if let url = TempFileExporter.writeTempData(name: fileName, data: data) {
            exportURL = url
            showShareSheet = true
        }
    }
}
