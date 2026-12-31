import SwiftUI
import UIKit

struct ScreenAreaEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    @State private var config: ScreenAreaConfig = .default
    @State private var sampleImage: UIImage?
    @State private var showPicker = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 16) {
                Text("设置录屏识题时仅识别屏幕的哪一部分，可大幅提高 OCR 准确率并减少干扰文字。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Phone screen visual preview
                GeometryReader { _ in
                    ZStack(alignment: .topLeading) {
                        if let img = sampleImage {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 220, height: 440)
                                .clipped()
                        } else {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                                .overlay(
                                    VStack(spacing: 14) {
                                        RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.2)).frame(width: 150, height: 14)
                                        RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.2)).frame(width: 170, height: 14)
                                        RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.14)).frame(width: 140, height: 12)
                                        Spacer().frame(height: 16)
                                        RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.10)).frame(width: 170, height: 34)
                                        RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.10)).frame(width: 170, height: 34)
                                    }
                                )
                        }

                        // 10-band helper grid lines
                        VStack(spacing: 0) {
                            ForEach(0..<10, id: \.self) { i in
                                Rectangle()
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                                    .frame(height: 44)
                                    .overlay(alignment: .topLeading) {
                                        Text("\(i + 1)")
                                            .font(.system(size: 8))
                                            .foregroundColor(.secondary.opacity(0.7))
                                            .padding(2)
                                    }
                            }
                        }

                        // Active crop rectangle
                        let x = config.leftRatio * 220
                        let y = config.topRatio * 440
                        let w = max(20, (config.rightRatio - config.leftRatio) * 220)
                        let h = max(24, (config.bottomRatio - config.topRatio) * 440)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(0.20))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(Color.accentColor, lineWidth: 2)
                            )
                            .frame(width: w, height: h)
                            .offset(x: x, y: y)
                    }
                    .frame(width: 220, height: 440)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(Color.primary.opacity(0.18), lineWidth: 2)
                    )
                    .frame(maxWidth: .infinity)
                }
                .frame(height: 450)

                VStack(spacing: 12) {
                    SliderRow(label: "上边界", value: Binding(
                        get: { config.topRatio },
                        set: { config.topRatio = min($0, config.bottomRatio - 0.10) }
                    ))
                    SliderRow(label: "下边界", value: Binding(
                        get: { config.bottomRatio },
                        set: { config.bottomRatio = max($0, config.topRatio + 0.10) }
                    ))
                    SliderRow(label: "左边界", value: Binding(
                        get: { config.leftRatio },
                        set: { config.leftRatio = min($0, config.rightRatio - 0.15) }
                    ))
                    SliderRow(label: "右边界", value: Binding(
                        get: { config.rightRatio },
                        set: { config.rightRatio = max($0, config.leftRatio + 0.15) }
                    ))
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack(spacing: 12) {
                    Button {
                        showPicker = true
                    } label: {
                        Label("导入示例截图", systemImage: "photo")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        config = .default
                    } label: {
                        Label("恢复默认", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("屏幕识别区域")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    appState.database.saveScreenArea(config)
                    appState.showToast("已保存屏幕识别区域")
                    dismiss()
                }
            }
        }
        .onAppear {
            config = appState.database.fetchScreenArea()
        }
        .sheet(isPresented: $showPicker) {
            PhotoPickerSheet { img in
                sampleImage = img
            }
        }
    }
}

private struct SliderRow: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .frame(width: 52, alignment: .leading)
            Slider(value: $value, in: 0...1)
            Text("\(Int(round(value * 100)))%")
                .font(.caption.monospacedDigit())
                .foregroundColor(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }
}
