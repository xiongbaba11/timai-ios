import SwiftUI

struct SettingsTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    @State private var apiKeyDraft: String = ""
    @State private var testingAI = false
    @State private var aiTestResult: String?
    @State private var explainCacheCount = 0
    @State private var showClearCacheAlert = false

    var body: some View {
        NavigationView {
            Form {
                Section("刷题与识别") {
                    Stepper("模拟考试题数：\(settings.examQuestionCount) 题", value: $settings.examQuestionCount, in: 5...200, step: 5)
                    Stepper("扫描显示匹配数：\(settings.scanResultCount) 条", value: $settings.scanResultCount, in: 1...10)
                    Picker("识别采样频率", selection: $settings.perfLevel) {
                        ForEach(ScanPerfLevel.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    Toggle("普通练习默认展开答案（背题）", isOn: $settings.autoShowAnswerInPractice)
                    NavigationLink {
                        ScreenAreaEditorView()
                            .environmentObject(appState)
                    } label: {
                        Label("屏幕识别区域设置", systemImage: "viewfinder")
                    }
                }

                Section("画中画悬浮窗外观") {
                    PiPPreviewCard(style: settings.pipStyle)
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))

                    ColorPicker("背景颜色", selection: Binding(
                        get: { Color(hex: settings.pipStyle.backgroundHex) },
                        set: { settings.pipStyle.backgroundHex = $0.hexString }
                    ), supportsOpacity: false)

                    ColorPicker("题干文字颜色", selection: Binding(
                        get: { Color(hex: settings.pipStyle.questionHex) },
                        set: { settings.pipStyle.questionHex = $0.hexString }
                    ), supportsOpacity: false)

                    ColorPicker("答案文字颜色", selection: Binding(
                        get: { Color(hex: settings.pipStyle.answerHex) },
                        set: { settings.pipStyle.answerHex = $0.hexString }
                    ), supportsOpacity: false)

                    Stepper("题目最大行数：\(settings.pipStyle.questionMaxLines) 行", value: $settings.pipStyle.questionMaxLines, in: 1...8)
                    Stepper("答案最大行数：\(settings.pipStyle.answerMaxLines) 行", value: $settings.pipStyle.answerMaxLines, in: 1...10)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("答案 / 题目字号比")
                            Spacer()
                            Text(String(format: "%.2f : 1", settings.pipStyle.answerToQuestionFontRatio))
                                .font(.subheadline.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $settings.pipStyle.answerToQuestionFontRatio, in: 0.8...2.0, step: 0.05)
                    }

                    Button("恢复默认配色与排版") {
                        settings.resetPiPStyle()
                        Haptics.light()
                    }
                }

                Section {
                    Toggle("启用可选 AI 增强（BYOK）", isOn: $settings.aiEnabled)

                    if settings.aiEnabled {
                        TextField("API Base URL", text: $settings.aiBaseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)

                        TextField("模型名称（如 gpt-4o-mini）", text: $settings.aiModel)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)

                        SecureField("API Key（安全保存在系统钥匙串）", text: $apiKeyDraft)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .onChange(of: apiKeyDraft) { newVal in
                                KeychainStore.save(newVal, account: KeychainStore.aiAPIKeyAccount)
                            }

                        Button {
                            testAIConnection()
                        } label: {
                            HStack {
                                Text("测试 API 连接")
                                Spacer()
                                if testingAI { ProgressView().scaleEffect(0.8) }
                            }
                        }
                        .disabled(testingAI)

                        if let res = aiTestResult {
                            Text(res)
                                .font(.caption)
                                .foregroundColor(res.contains("成功") ? .green : .red)
                        }
                    }

                    Button(role: .destructive) {
                        showClearCacheAlert = true
                    } label: {
                        HStack {
                            Text("清除已缓存的 AI 解析")
                            Spacer()
                            Text("\(explainCacheCount) 条")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                    }
                    .disabled(explainCacheCount == 0)
                } header: {
                    Text("可选 AI 增强（默认关闭）")
                } footer: {
                    Text("关闭时本应用完全零联网。开启并填写你自己的 OpenAI 兼容 API Key 后，可在刷题页获取 AI 解析，或在题库页进行智能导题。密钥仅存于本机 Keychain。")
                }

                Section("数据与备份") {
                    NavigationLink {
                        BackupRestoreView()
                            .environmentObject(appState)
                    } label: {
                        Label("本地备份与恢复（.timaibak）", systemImage: "externaldrive.badge.checkmark")
                    }
                }

                Section("关于题脉") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("1.0.1 (Build 2)")
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("最低系统要求")
                        Spacer()
                        Text("iOS 15.4")
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("OCR 引擎")
                        Spacer()
                        Text("Apple Vision（离线）")
                            .foregroundColor(.secondary)
                    }
                    Text("题脉为全新净室重构的纯原生学习工具：零广告、零埋点、无需登录、无任何会员限制，所有题库数据均由用户本地持有。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.vertical, 2)
                }
            }
            .navigationTitle("设置")
            .onAppear {
                apiKeyDraft = KeychainStore.load(account: KeychainStore.aiAPIKeyAccount)
                explainCacheCount = appState.database.explanationCacheCount()
            }
            .alert("确定清除所有解析缓存？", isPresented: $showClearCacheAlert) {
                Button("清除", role: .destructive) {
                    appState.database.clearAllExplanations()
                    explainCacheCount = 0
                    appState.showToast("已清除 AI 解析缓存")
                }
                Button("取消", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
    }

    private func testAIConnection() {
        testingAI = true
        aiTestResult = nil
        Task {
            do {
                let reply = try await BYOKAIService.testConnection(settings: settings)
                aiTestResult = "连接成功：\(reply)"
            } catch {
                aiTestResult = "连接失败：\(error.localizedDescription)"
            }
            testingAI = false
        }
    }
}
