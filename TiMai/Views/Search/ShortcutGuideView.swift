import SwiftUI

struct ShortcutGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    @State private var testQuery = "CPU 的中文全称"
    @State private var testOutput = ""

    var body: some View {
        NavigationView {
            List {
                Section("快捷指令配置（iOS 15.4 原生支持）") {
                    StepRow(number: "1", title: "打开系统「快捷指令」App", detail: "点击右上角「+」新建快捷指令，命名为「题脉查题」。")
                    StepRow(number: "2", title: "添加「截屏」操作", detail: "如需文字查题也可改为「获取剪贴板」。")
                    StepRow(number: "3", title: "添加「题脉搜题」操作", detail: "搜索「题脉」并选择「题脉搜题」，将上一步的截屏传入「题目截图」参数。")
                    StepRow(number: "4", title: "添加「显示结果」操作", detail: "将「题脉搜题」返回的答案传给「显示结果」弹窗，即可在任何 App 上方直接看到答案。")
                    StepRow(number: "5", title: "绑定触发方式（推荐）", detail: "前往系统「设置 → 辅助功能 → 触控 → 轻点背面 / 辅助触控」，将双击或长按绑定到「题脉查题」。")
                }

                Section("同步联动说明") {
                    Label("主 App 关闭时也能直接查询共享题库", systemImage: "checkmark.shield")
                        .font(.subheadline)
                    Label("当前搜题范围（\(appState.scopeSummaryText)）自动共享", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline)
                    Label("若画中画正在运行，快捷指令结果会同步刷新到小窗", systemImage: "pip")
                        .font(.subheadline)
                }

                Section("本地测试（模拟快捷指令查询）") {
                    TextField("输入测试题干", text: $testQuery)
                    Button("立即测试匹配") {
                        let hits = appState.search(query: testQuery, limit: 3)
                        if let first = hits.first {
                            testOutput = "匹配度 \(Int(round(first.score * 100)))%\n\(first.item.question)\n答案：\(first.item.formattedAnswerDisplay)"
                        } else {
                            testOutput = "未找到匹配题目，请确认题库已导入。"
                        }
                        Haptics.light()
                    }
                    if !testOutput.isEmpty {
                        Text(testOutput)
                            .font(.subheadline)
                            .foregroundColor(.green)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("快捷指令搜题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct StepRow: View {
    let number: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundColor(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor, in: Circle())
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
    }
}
