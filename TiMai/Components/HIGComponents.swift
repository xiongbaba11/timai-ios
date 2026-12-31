import SwiftUI
import UIKit
import PhotosUI

// MARK: - Haptics Helper

public enum Haptics {
    public static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    public static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    public static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    public static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

// MARK: - SwiftUI Color Hex Conversion

public extension Color {
    init(hex: String) {
        self.init(UIColor(hex: hex))
    }

    var hexString: String {
        UIColor(self).hexString
    }
}

// MARK: - Toast Banner

struct ToastBanner: View {
    let message: String
    let isError: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(isError ? .orange : .green)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundColor(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 4)
    }
}

// MARK: - Empty State Card (iOS 15.4 replacement for ContentUnavailableView)

struct EmptyStateCard: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .light))
                .foregroundColor(.secondary)
            Text(title)
                .font(.headline)
                .foregroundColor(.primary)
            Text(message)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle = actionTitle, let action = action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Question Type Badge

struct TypeBadge: View {
    let type: QuestionType

    private var tint: Color {
        switch type {
        case .singleChoice: return .blue
        case .multiChoice: return .indigo
        case .trueFalse: return .orange
        case .fillBlank: return .teal
        case .shortAnswer: return .purple
        case .other: return .gray
        }
    }

    var body: some View {
        Text(type.shortName)
            .font(.caption2.weight(.semibold))
            .foregroundColor(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

// MARK: - Search Match Card

struct QuestionResultCard: View {
    let match: SearchMatch
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(spacing: 6) {
                TypeBadge(type: match.item.type)
                Text(match.bankTitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("\(Int(round(match.score * 100)))%")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundColor(match.score >= 0.7 ? .green : .secondary)
            }

            Text(match.item.question)
                .font(compact ? .subheadline.weight(.medium) : .body.weight(.medium))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if !compact && !match.item.options.isEmpty && match.item.type != .trueFalse {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(match.item.options.enumerated()), id: \.offset) { idx, opt in
                        let letter = String(UnicodeScalar(65 + idx)!)
                        let isCorrect = match.item.answerLetters.contains(letter)
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(letter).")
                                .font(.caption.weight(isCorrect ? .bold : .regular))
                                .foregroundColor(isCorrect ? .green : .secondary)
                            Text(opt)
                                .font(.caption)
                                .foregroundColor(isCorrect ? .green : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundColor(.green)
                    .padding(.top, 2)
                Text(match.item.formattedAnswerDisplay)
                    .font(compact ? .subheadline.weight(.bold) : .callout.weight(.bold))
                    .foregroundColor(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(compact ? 12 : 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
        )
    }
}

// MARK: - Search Scope Sheet (Multi-Bank Filter)

struct SearchScopeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button {
                        settings.selectedBankIDs.removeAll()
                        Haptics.light()
                    } label: {
                        HStack {
                            Label("全部题库", systemImage: "books.vertical.fill")
                                .foregroundColor(.primary)
                            Spacer()
                            if settings.selectedBankIDs.isEmpty {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.accentColor)
                                    .font(.body.weight(.semibold))
                            }
                        }
                    }
                } footer: {
                    Text("不勾选具体题库时默认在全部本地题库中检索。该范围同样同步至录屏悬浮与快捷指令。")
                }

                Section("指定搜题范围") {
                    if appState.banks.isEmpty {
                        Text("暂无题库，请先前往「题库」页导入。")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(appState.banks) { bank in
                            Button {
                                toggle(bank.tid)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bank.title)
                                            .foregroundColor(.primary)
                                        Text("\(bank.questionCount) 题 · \(bank.bankType.label)")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if settings.selectedBankIDs.contains(bank.tid) {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(.accentColor)
                                            .font(.body.weight(.semibold))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("搜题范围")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func toggle(_ tid: String) {
        if settings.selectedBankIDs.contains(tid) {
            settings.selectedBankIDs.remove(tid)
        } else {
            settings.selectedBankIDs.insert(tid)
        }
        Haptics.light()
    }
}

// MARK: - Import Confirmation Sheet

struct ImportConfirmSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @State private var title: String = ""

    var body: some View {
        NavigationView {
            Form {
                Section("题库名称") {
                    TextField("请输入题库名称", text: $title)
                }

                Section("识别预览（共 \(appState.pendingImportDrafts.count) 题）") {
                    ForEach(appState.pendingImportDrafts.prefix(5)) { draft in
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
                        .padding(.vertical, 2)
                    }
                    if appState.pendingImportDrafts.count > 5 {
                        Text("以及另外 \(appState.pendingImportDrafts.count - 5) 道题目…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("确认导入题库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        appState.pendingImportDrafts = []
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        appState.commitPendingImport(title: title)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.pendingImportDrafts.isEmpty)
                }
            }
            .onAppear {
                title = appState.pendingImportTitle
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - PHPickerViewController Wrapper (iOS 15.4 native)

struct PhotoPickerSheet: UIViewControllerRepresentable {
    let onPicked: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPicked: (UIImage?) -> Void
        init(onPicked: @escaping (UIImage?) -> Void) { self.onPicked = onPicked }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else {
                onPicked(nil)
                return
            }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                DispatchQueue.main.async {
                    self.onPicked(object as? UIImage)
                }
            }
        }
    }
}

// MARK: - UIActivityViewController Wrapper (Share / Export)

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Exportable Temporary File Helper

enum TempFileExporter {
    static func writeTempFile(name: String, content: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    static func writeTempData(name: String, data: Data) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
