import SwiftUI
import ReplayKit

struct ScreenRecognitionView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var coordinator = ScreenSearchCoordinator.shared
    @ObservedObject private var pip = PiPManager.shared

    var body: some View {
        NavigationView {
            List {
                Section("悬浮展示预览") {
                    PiPPreviewCard(
                        style: settings.pipStyle,
                        question: coordinator.lastRecognizedText.isEmpty ? "开始录屏后，这里与画中画会实时显示题干" : coordinator.lastRecognizedText,
                        answer: coordinator.lastMatches.first.map { "答案：\($0.item.formattedAnswerDisplay)" } ?? "等待识别题目…"
                    )
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                }

                Section("启动步骤") {
                    HStack {
                        Label("1. 本地接收服务", systemImage: coordinator.isListening ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                            .foregroundColor(coordinator.isListening ? .green : .primary)
                        Spacer()
                        Button(coordinator.isListening ? "已开启" : "开启") {
                            coordinator.startListening()
                            if settings.outputMode == .notification {
                                coordinator.requestNotificationPermissionIfNeeded()
                            }
                            Haptics.light()
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack {
                        Label("2. 画中画悬浮窗", systemImage: pip.isPiPActive ? "pip.fill" : "pip.enter")
                            .foregroundColor(pip.isPiPActive ? .green : .primary)
                        Spacer()
                        Button(pip.isPiPActive ? "停止" : "开启悬浮窗") {
                            if pip.isPiPActive {
                                pip.stop()
                            } else {
                                coordinator.startListening()
                                pip.start(style: settings.pipStyle)
                            }
                            Haptics.light()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!pip.isSupported)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("3. 开始系统录屏", systemImage: "record.circle")
                            Text("点击右侧按钮，选择「题脉录屏识题」")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        BroadcastPickerRepresentable(preferredExtension: AppGroupConstants.screenExtensionBundleID)
                            .frame(width: 48, height: 48)
                    }

                    if coordinator.isListening || pip.isPiPActive {
                        Button(role: .destructive) {
                            coordinator.stopAll()
                            Haptics.medium()
                        } label: {
                            Label("停止全部悬浮与后台保活", systemImage: "stop.circle")
                        }
                    }
                }

                Section("识别配置") {
                    Picker("结果展示方式", selection: $settings.outputMode) {
                        ForEach(ScreenOutputMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .onChange(of: settings.outputMode) { newMode in
                        if newMode == .notification {
                            coordinator.requestNotificationPermissionIfNeeded()
                        }
                    }

                    NavigationLink {
                        ScreenAreaEditorView()
                            .environmentObject(appState)
                    } label: {
                        Label("调整屏幕识别区域", systemImage: "viewfinder")
                    }

                    Picker("采样频率（性能档位）", selection: $settings.perfLevel) {
                        ForEach(ScanPerfLevel.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                }

                Section("实时状态") {
                    LabeledContentRow(label: "画中画状态", value: pip.statusMessage)
                    LabeledContentRow(label: "录屏连接", value: coordinator.isBroadcastConnected ? "已连接" : "未连接")
                    LabeledContentRow(label: "已接收画面帧", value: "\(coordinator.frameCount)")
                    if let err = coordinator.lastError {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }

                if !coordinator.lastMatches.isEmpty {
                    Section("最近匹配结果") {
                        ForEach(coordinator.lastMatches.prefix(3)) { match in
                            QuestionResultCard(match: match, compact: true)
                                .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("录屏悬浮查题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("测试悬浮") {
                        coordinator.startListening()
                        pip.updateContent(
                            question: "测试题：计算机中 CPU 的中文全称是什么？",
                            answer: "答案：A. 中央处理器",
                            style: settings.pipStyle
                        )
                        if settings.outputMode == .notification {
                            coordinator.requestNotificationPermissionIfNeeded()
                            coordinator.postLocalNotification(title: "测试题：CPU 中文全称是什么？", body: "答案：A. 中央处理器")
                        } else if !pip.isPiPActive {
                            pip.start(style: settings.pipStyle)
                        }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct LabeledContentRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
        }
    }
}

struct BroadcastPickerRepresentable: UIViewRepresentable {
    let preferredExtension: String

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = preferredExtension
        picker.showsMicrophoneButton = false
        for sub in picker.subviews {
            if let btn = sub as? UIButton {
                let config = UIImage.SymbolConfiguration(pointSize: 28, weight: .regular)
                btn.setImage(UIImage(systemName: "record.circle.fill", withConfiguration: config), for: .normal)
                btn.tintColor = .systemRed
            }
        }
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
