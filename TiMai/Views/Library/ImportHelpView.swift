import SwiftUI

struct ImportHelpView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var shareURL: URL?
    @State private var showShare = false

    var body: some View {
        NavigationView {
            List {
                Section("支持的导入格式") {
                    FormatRow(ext: "TXT", detail: "自动识别 UTF-8 / UTF-16 / GB18030，支持块状题库和 Tab 分隔行格式。")
                    FormatRow(ext: "XLSX", detail: "原生纯 Swift ZIP+XML 解析，自动识别表头（题型 / 题干 / A-K / 答案 / 解析）。")
                    FormatRow(ext: "CSV / TSV", detail: "标准表格格式，支持带引号多行字段。")
                    FormatRow(ext: "JSON", detail: "支持 [{question, options, answer, note}] 或 [{q, a, ans}] 数组格式。")
                    FormatRow(ext: "DOCX", detail: "自动提取 Word 文档正文段落，按 TXT 规则解析。")
                    FormatRow(ext: ".timaibak", detail: "题脉导出的完整备份文件，可一键恢复题库与解析缓存。")
                }

                Section("如何从微信 / QQ 导入？") {
                    Text("1. 在聊天中打开题库文件 → 点击右上角「…」→「用其他应用打开」→ 选择「题脉」。\n2. 也可先「存储到文件」，再回到题脉「题库」页点击右上角「+」导入。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .padding(.vertical, 4)
                }

                Section("一键导出示例模板") {
                    Button {
                        share(name: "题脉示例模板.txt", content: QuestionImportParser.sampleTXT)
                    } label: {
                        Label("导出 TXT 示例模板", systemImage: "doc.text")
                    }
                    Button {
                        share(name: "题脉示例模板.csv", content: QuestionImportParser.sampleCSV)
                    } label: {
                        Label("导出 CSV / Excel 示例模板", systemImage: "tablecells")
                    }
                    Button {
                        share(name: "题脉示例模板.json", content: QuestionImportParser.sampleJSON)
                    } label: {
                        Label("导出 JSON 示例模板", systemImage: "curlybraces")
                    }
                }

                Section("TXT 标准排版示例") {
                    Text(QuestionImportParser.sampleTXT)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.primary)
                        .padding(.vertical, 4)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("格式说明与模板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showShare) {
                if let url = shareURL {
                    ShareSheet(items: [url])
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func share(name: String, content: String) {
        if let url = TempFileExporter.writeTempFile(name: name, content: content) {
            shareURL = url
            showShare = true
        }
    }
}

private struct FormatRow: View {
    let ext: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(ext)
                .font(.caption.weight(.bold))
                .foregroundColor(.accentColor)
                .frame(width: 68, alignment: .leading)
            Text(detail)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}
