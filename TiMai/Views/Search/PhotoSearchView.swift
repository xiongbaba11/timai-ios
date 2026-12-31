import SwiftUI
import UIKit

struct PhotoSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    @State private var showPicker = true
    @State private var selectedImage: UIImage?
    @State private var recognizedText: String = ""
    @State private var isRecognizing = false
    @State private var matches: [SearchMatch] = []

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    if let img = selectedImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .frame(maxWidth: .infinity)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        EmptyStateCard(
                            systemImage: "photo.on.rectangle.angled",
                            title: "选择题目截图",
                            message: "图片仅在本机使用 Apple Vision 离线识别，不会上传到任何服务器。",
                            actionTitle: "打开相册"
                        ) {
                            showPicker = true
                        }
                    }

                    if isRecognizing {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在离线识别文字…")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding()
                    } else if selectedImage != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("识别文字（可直接修改）")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("重新检索") {
                                    runSearch()
                                }
                                .font(.footnote.weight(.semibold))
                            }
                            TextEditor(text: $recognizedText)
                                .frame(minHeight: 80)
                                .padding(8)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        if matches.isEmpty {
                            EmptyStateCard(
                                systemImage: "magnifyingglass",
                                title: "暂未匹配到题目",
                                message: "可删减干扰文字后点击「重新检索」。"
                            )
                        } else {
                            Text("匹配结果（\(matches.count)）")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(.secondary)
                            ForEach(matches) { match in
                                QuestionResultCard(match: match)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("相册识图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("重选") { showPicker = true }
                }
            }
            .sheet(isPresented: $showPicker) {
                PhotoPickerSheet { image in
                    if let image = image {
                        selectedImage = image
                        recognize(image)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func recognize(_ image: UIImage) {
        isRecognizing = true
        matches = []
        guard let data = image.jpegData(compressionQuality: 0.85) else {
            isRecognizing = false
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let text = (try? VisionOCRService.recognizeText(imageData: data, maxDimension: 1600, accurate: true).text) ?? ""
            DispatchQueue.main.async {
                self.recognizedText = text
                self.isRecognizing = false
                self.runSearch()
            }
        }
    }

    private func runSearch() {
        matches = appState.search(query: recognizedText, limit: settings.scanResultCount)
    }
}
