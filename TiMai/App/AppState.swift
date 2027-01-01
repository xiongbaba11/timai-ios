import Foundation
import SwiftUI
import UIKit
import Combine

@MainActor
public final class AppState: ObservableObject {
    public let database: TiMaiDatabase
    public let settings: SettingsStore
    public let searchEngine = SearchEngine()
    public let coordinator = ScreenSearchCoordinator.shared
    public let pipManager = PiPManager.shared

    @Published public var banks: [QuestionBank] = []
    @Published public var selectedTab: Int = 0
    @Published public var isIndexing: Bool = false
    @Published public var totalIndexedQuestions: Int = 0

    // Toast feedback banner
    @Published public var toastMessage: String?
    @Published public var toastIsError: Bool = false
    private var toastTask: Task<Void, Never>?

    // Pending file import (from Files / WeChat "Open in...")
    @Published public var pendingImportTitle: String = ""
    @Published public var pendingImportDrafts: [ParsedQuestionDraft] = []
    @Published public var pendingBackupArchive: BackupArchive?
    @Published public var showImportConfirmSheet: Bool = false
    @Published public var showRestoreConfirmAlert: Bool = false

    private var cancellables = Set<AnyCancellable>()

    public init(database: TiMaiDatabase = .shared, settings: SettingsStore = .shared) {
        self.database = database
        self.settings = settings
        self.coordinator.configure(database: database, searchEngine: searchEngine, settings: settings)
        self.reloadAllData()

        settings.$pipStyle
            .dropFirst()
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] style in
                guard let self = self, self.pipManager.isPiPActive else { return }
                self.pipManager.refreshStyle(style)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { [weak self] _ in
                self?.coordinator.stopAll()
            }
            .store(in: &cancellables)
    }

    public func reloadAllData() {
        let loadedBanks = database.fetchBanks()
        self.banks = loadedBanks
        // Prune stale selected bank IDs
        let validIDs = Set(loadedBanks.map(\.tid))
        let pruned = settings.selectedBankIDs.intersection(validIDs)
        if pruned != settings.selectedBankIDs {
            settings.selectedBankIDs = pruned
        }
        rebuildSearchIndex(banks: loadedBanks)
    }

    private func rebuildSearchIndex(banks: [QuestionBank]) {
        isIndexing = true
        let db = self.database
        let engine = self.searchEngine
        DispatchQueue.global(qos: .userInitiated).async {
            let allQuestions = db.fetchQuestions()
            engine.rebuild(banks: banks, questions: allQuestions)
            DispatchQueue.main.async {
                self.totalIndexedQuestions = allQuestions.count
                self.isIndexing = false
            }
        }
    }

    public func search(query: String, limit: Int? = nil) -> [SearchMatch] {
        let allowed = settings.selectedBankIDs.isEmpty ? nil : settings.selectedBankIDs
        return searchEngine.search(
            query: query,
            allowedBankIDs: allowed,
            topN: limit ?? settings.scanResultCount
        )
    }

    public var scopeSummaryText: String {
        if settings.selectedBankIDs.isEmpty {
            return "全部题库（\(banks.count)）"
        }
        let names = banks.filter { settings.selectedBankIDs.contains($0.tid) }.map(\.title)
        if names.isEmpty { return "全部题库" }
        if names.count == 1 { return names[0] }
        return "已选 \(names.count) 个题库"
    }

    public func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        toastMessage = message
        toastIsError = isError
        if isError {
            Haptics.error()
        } else {
            Haptics.success()
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    self.toastMessage = nil
                }
            }
        }
    }

    public func handleIncomingURL(_ url: URL) {
        do {
            let parsed = try QuestionImportParser.parseFile(at: url)
            switch parsed {
            case .questions(let suggestedTitle, let items):
                pendingImportTitle = suggestedTitle.isEmpty ? "导入题库" : suggestedTitle
                pendingImportDrafts = items
                selectedTab = 1
                showImportConfirmSheet = true
            case .backup(let archive):
                pendingBackupArchive = archive
                selectedTab = 1
                showRestoreConfirmAlert = true
            }
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func commitPendingImport(title: String, sourceType: BankSourceType = .localImport, desc: String = "") {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !pendingImportDrafts.isEmpty else { return }
        let tid = UUID().uuidString
        let items = pendingImportDrafts.enumerated().map { idx, draft in
            QuestionItem(
                qid: "\(tid)-\(idx)",
                tid: tid,
                question: draft.question,
                options: draft.options,
                answer: draft.answer,
                type: draft.type,
                note: draft.note,
                sortOrder: idx
            )
        }
        let bank = QuestionBank(
            tid: tid,
            title: cleanTitle,
            desc: desc.isEmpty ? "导入于 \(Self.shortDateString(Date()))，共 \(items.count) 题" : desc,
            bankType: sourceType,
            questionCount: items.count,
            updatedAt: Date(),
            version: "1.0",
            sourceInfo: sourceType == .aiGenerated ? "BYOK AI 导题" : "本地文件导入"
        )
        if database.saveBank(bank, questions: items) {
            reloadAllData()
            showToast("已导入「\(cleanTitle)」共 \(items.count) 题")
        } else {
            showToast("保存题库失败，请重试", isError: true)
        }
        pendingImportDrafts = []
        showImportConfirmSheet = false
    }

    public func commitPendingBackupRestore() {
        guard let archive = pendingBackupArchive else { return }
        let result = database.restoreBackup(archive)
        reloadAllData()
        showToast("已恢复 \(result.importedBanks) 个题库（\(result.importedQuestions) 题）")
        pendingBackupArchive = nil
    }

    public static func shortDateString(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt.string(from: date)
    }
}
