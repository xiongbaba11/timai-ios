import SwiftUI
import Combine

struct ExerciseView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    let bank: QuestionBank
    let mode: ExerciseMode
    let typeFilter: QuestionType?

    @State private var questions: [QuestionItem] = []
    @State private var currentIndex: Int = 0
    @State private var sortOrder: ExerciseSortOrder = .sequential
    @State private var showAnswer: Bool = false

    // User selections per qid (e.g. ["A"] or ["A","C"])
    @State private var selections: [String: Set<String>] = [:]
    @State private var revealedQIDs: Set<String> = []

    // Mock exam timer
    @State private var examSeconds: Int = 0
    @State private var showExamResult = false
    @State private var examTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    // Sheets & AI explanation
    @State private var showAnswerCardSheet = false
    @State private var showEditorSheet = false
    @State private var aiExplainText: String?
    @State private var aiExplainLoading = false
    @State private var aiExplainError: String?

    private var currentQuestion: QuestionItem? {
        guard !questions.isEmpty, currentIndex >= 0, currentIndex < questions.count else { return nil }
        return questions[currentIndex]
    }

    private var progressKeyTypes: String {
        typeFilter.map { String($0.rawValue) } ?? "all"
    }

    var body: some View {
        Group {
            if questions.isEmpty {
                EmptyStateCard(
                    systemImage: "doc.text.magnifyingglass",
                    title: "当前模式暂无题目",
                    message: "请返回题库详情尝试其他练习模式。"
                )
            } else if let q = currentQuestion {
                VStack(spacing: 0) {
                    topProgressBar
                    Divider()

                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 16) {
                            questionBody(q)
                            if showAnswer || revealedQIDs.contains(q.qid) {
                                answerAndExplainSection(q)
                            }
                        }
                        .padding(16)
                    }
                    .gesture(
                        DragGesture(minimumDistance: 36, coordinateSpace: .local)
                            .onEnded { val in
                                if val.translation.width < -60 {
                                    goNext()
                                } else if val.translation.width > 60 {
                                    goPrevious()
                                }
                            }
                    )

                    Divider()
                    bottomControlBar(q)
                }
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(typeFilter?.displayName ?? mode.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(content: { exerciseToolbarContent })
        .onAppear {
            loadQuestions()
            showAnswer = settings.autoShowAnswerInPractice && mode != .mockExam
        }
        .onReceive(examTimer) { _ in
            if mode == .mockExam && !showExamResult && !questions.isEmpty {
                examSeconds += 1
            }
        }
        .onChange(of: currentIndex) { newIdx in
            saveProgress(index: newIdx)
            loadCachedExplain()
        }
        .sheet(isPresented: $showAnswerCardSheet) {
            answerCardSheet
        }
        .sheet(isPresented: $showEditorSheet) {
            if let q = currentQuestion {
                QuestionEditorView(bank: bank, existing: q) { updated in
                    if let idx = questions.firstIndex(where: { $0.qid == updated.qid }) {
                        questions[idx] = updated
                    }
                    appState.reloadAllData()
                }
            }
        }
        .sheet(isPresented: $showExamResult) {
            ExamResultView(
                bankTitle: bank.title,
                questions: questions,
                selections: selections,
                timeCostSeconds: examSeconds
            ) {
                // Retry mock exam
                selections.removeAll()
                revealedQIDs.removeAll()
                examSeconds = 0
                currentIndex = 0
                loadQuestions()
                showExamResult = false
            } onExit: {
                showExamResult = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    dismiss()
                }
            }
        }
    }

    private var topProgressBar: some View {
        VStack(spacing: 6) {
            ProgressView(value: Double(currentIndex + 1), total: Double(max(1, questions.count)))
                .tint(.accentColor)
            HStack {
                Text("第 \(currentIndex + 1) / \(questions.count) 题")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundColor(.secondary)
                Spacer()
                if mode != .mockExam {
                    Toggle("背题模式", isOn: $showAnswer)
                        .labelsHidden()
                        .scaleEffect(0.8)
                    Text("背题")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground))
    }

    private func questionBody(_ q: QuestionItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                TypeBadge(type: q.type)
                Spacer()
                Button {
                    showEditorSheet = true
                } label: {
                    Label("纠错", systemImage: "pencil")
                        .font(.caption)
                }
                .foregroundColor(.secondary)
            }

            Text(q.question)
                .font(.title3.weight(.medium))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if !q.options.isEmpty {
                let selected = selections[q.qid] ?? []
                let revealed = showAnswer || revealedQIDs.contains(q.qid)
                VStack(spacing: 10) {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { idx, opt in
                        let letter = String(UnicodeScalar(65 + idx)!)
                        let isSelected = selected.contains(letter)
                        let isCorrectOpt = q.answerLetters.contains(letter)
                        OptionButtonRow(
                            letter: letter,
                            text: opt,
                            isSelected: isSelected,
                            isRevealed: revealed,
                            isCorrectOption: isCorrectOpt
                        ) {
                            handleOptionTap(letter: letter, for: q)
                        }
                    }
                }

                if q.type == .multiChoice && !revealed {
                    Button {
                        submitCurrentMultipleChoice(q)
                    } label: {
                        Text("确认答案")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty)
                    .padding(.top, 4)
                }
            } else if !showAnswer && !revealedQIDs.contains(q.qid) {
                Button {
                    revealedQIDs.insert(q.qid)
                    Haptics.light()
                } label: {
                    Label("显示参考答案", systemImage: "eye")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .padding(.top, 8)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func answerAndExplainSection(_ q: QuestionItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundColor(.green)
                Text("参考答案")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.green)
            }

            Text(q.formattedAnswerDisplay)
                .font(.headline)
                .foregroundColor(.green)
                .fixedSize(horizontal: false, vertical: true)

            if !q.note.isEmpty {
                Divider()
                Text("题目解析")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Text(q.note)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let cached = aiExplainText, !cached.isEmpty {
                Divider()
                HStack {
                    Label("AI 深度解析（已缓存离线可用）", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.accentColor)
                    Spacer()
                }
                Text(cached)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if settings.aiEnabled {
                if aiExplainLoading {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.85)
                        Text("正在请求 AI 解析…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                } else {
                    Button {
                        fetchAIExplanation(for: q)
                    } label: {
                        Label(aiExplainText == nil ? "获取 AI 解析" : "刷新 AI 解析", systemImage: "sparkles")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                }
                if let err = aiExplainError {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func bottomControlBar(_ q: QuestionItem) -> some View {
        HStack(spacing: 10) {
            Button {
                goPrevious()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 36)
            }
            .buttonStyle(.bordered)
            .disabled(currentIndex == 0)

            Button {
                toggleFavorite(q)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: q.isFavorite ? "star.fill" : "star")
                        .foregroundColor(q.isFavorite ? .orange : .secondary)
                    Text("收藏")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
            }

            Button {
                toggleWrong(q)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: q.isWrong ? "xmark.circle.fill" : "xmark.circle")
                        .foregroundColor(q.isWrong ? .red : .secondary)
                    Text("错题")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
            }

            if mode == .mockExam && currentIndex == questions.count - 1 {
                Button("交卷") {
                    showExamResult = true
                    Haptics.success()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    goNext()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 36)
                }
                .buttonStyle(.borderedProminent)
                .disabled(currentIndex >= questions.count - 1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground))
    }

    @ToolbarContentBuilder
    private var exerciseToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            HStack(spacing: 12) {
                if mode == .mockExam {
                    Text(formatTime(examSeconds))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundColor(.accentColor)
                } else {
                    Button {
                        toggleSortOrder()
                    } label: {
                        Image(systemName: sortOrder == .sequential ? "arrow.right.arrow.left" : "shuffle")
                    }
                    .accessibilityLabel(sortOrder == .sequential ? "切换为乱序" : "切换为顺序")
                }

                Button {
                    showAnswerCardSheet = true
                } label: {
                    Image(systemName: "square.grid.3x3")
                }
                .accessibilityLabel("答题卡")
            }
        }
    }

    private var answerCardSheet: some View {
        AnswerCardSheetView(
            questions: questions,
            selections: selections,
            currentIndex: currentIndex,
            isMockExam: mode == .mockExam,
            onSelect: { idx in
                currentIndex = idx
                showAnswerCardSheet = false
            },
            onSubmitExam: {
                showAnswerCardSheet = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    showExamResult = true
                }
            },
            onClose: {
                showAnswerCardSheet = false
            }
        )
    }

    // MARK: - Actions

    private func loadQuestions() {
        var list: [QuestionItem]
        switch mode {
        case .sequential:
            list = appState.database.fetchQuestions(tid: bank.tid)
        case .byType:
            list = appState.database.fetchQuestions(tid: bank.tid, typeFilter: typeFilter)
        case .mockExam:
            list = appState.database.fetchQuestions(tid: bank.tid).shuffled()
            list = Array(list.prefix(max(1, settings.examQuestionCount)))
        case .wrongBook:
            list = appState.database.fetchQuestions(tid: bank.tid, wrongOnly: true)
        case .favorites:
            list = appState.database.fetchQuestions(tid: bank.tid, favoriteOnly: true)
        }
        if sortOrder == .random && mode != .mockExam {
            list.shuffle()
        }
        questions = list
        if mode != .mockExam {
            let saved = appState.database.fetchPosition(tid: bank.tid, mode: mode, timuTypes: progressKeyTypes, sortMode: sortOrder)
            currentIndex = min(max(0, saved), max(0, list.count - 1))
        } else {
            currentIndex = 0
        }
        loadCachedExplain()
    }

    private func handleOptionTap(letter: String, for q: QuestionItem) {
        if q.type == .multiChoice {
            var set = selections[q.qid] ?? []
            if set.contains(letter) { set.remove(letter) } else { set.insert(letter) }
            selections[q.qid] = set
            Haptics.light()
        } else {
            selections[q.qid] = [letter]
            let correct = q.isUserSelectionCorrect([letter])
            if correct {
                Haptics.success()
            } else {
                Haptics.error()
                markWrongSilently(q)
            }
            if mode != .mockExam {
                revealedQIDs.insert(q.qid)
            } else if currentIndex < questions.count - 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    goNext()
                }
            }
        }
    }

    private func submitCurrentMultipleChoice(_ q: QuestionItem) {
        let sel = selections[q.qid] ?? []
        if q.isUserSelectionCorrect(sel) {
            Haptics.success()
        } else {
            Haptics.error()
            markWrongSilently(q)
        }
        revealedQIDs.insert(q.qid)
    }

    private func markWrongSilently(_ q: QuestionItem) {
        guard !q.isWrong else { return }
        appState.database.setQuestionFlag(qid: q.qid, isWrong: true)
        if let idx = questions.firstIndex(where: { $0.qid == q.qid }) {
            questions[idx].isWrong = true
        }
    }

    private func toggleFavorite(_ q: QuestionItem) {
        let newVal = !q.isFavorite
        appState.database.setQuestionFlag(qid: q.qid, isFavorite: newVal)
        if let idx = questions.firstIndex(where: { $0.qid == q.qid }) {
            questions[idx].isFavorite = newVal
        }
        Haptics.light()
    }

    private func toggleWrong(_ q: QuestionItem) {
        let newVal = !q.isWrong
        appState.database.setQuestionFlag(qid: q.qid, isWrong: newVal)
        if let idx = questions.firstIndex(where: { $0.qid == q.qid }) {
            questions[idx].isWrong = newVal
        }
        Haptics.light()
    }

    private func toggleSortOrder() {
        sortOrder = (sortOrder == .sequential) ? .random : .sequential
        loadQuestions()
        appState.showToast(sortOrder == .sequential ? "已切换为顺序模式" : "已切换为随机乱序")
    }

    private func goPrevious() {
        if currentIndex > 0 { currentIndex -= 1 }
    }

    private func goNext() {
        if currentIndex < questions.count - 1 { currentIndex += 1 }
    }

    private func saveProgress(index: Int) {
        guard mode != .mockExam else { return }
        appState.database.savePosition(ExercisePosition(
            tid: bank.tid,
            mode: mode,
            timuTypes: progressKeyTypes,
            sortMode: sortOrder,
            currentIndex: index
        ))
    }

    private func loadCachedExplain() {
        aiExplainError = nil
        if let q = currentQuestion {
            aiExplainText = appState.database.fetchExplanation(cacheKey: q.explainCacheKey)
        } else {
            aiExplainText = nil
        }
    }

    private func fetchAIExplanation(for q: QuestionItem) {
        aiExplainLoading = true
        aiExplainError = nil
        Task {
            do {
                let text = try await BYOKAIService.explainQuestion(item: q, settings: settings)
                appState.database.saveExplanation(cacheKey: q.explainCacheKey, text: text)
                aiExplainText = text
            } catch {
                aiExplainError = error.localizedDescription
            }
            aiExplainLoading = false
        }
    }

    private func formatTime(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

private struct OptionButtonRow: View {
    let letter: String
    let text: String
    let isSelected: Bool
    let isRevealed: Bool
    let isCorrectOption: Bool
    let action: () -> Void

    private var borderColor: Color {
        if isRevealed {
            if isCorrectOption { return .green }
            if isSelected { return .red }
            return Color.primary.opacity(0.08)
        }
        return isSelected ? .accentColor : Color.primary.opacity(0.10)
    }

    private var fillColor: Color {
        if isRevealed {
            if isCorrectOption { return Color.green.opacity(0.12) }
            if isSelected { return Color.red.opacity(0.10) }
            return Color(.tertiarySystemGroupedBackground)
        }
        return isSelected ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemGroupedBackground)
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Text(letter)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(borderColor == Color.primary.opacity(0.08) || borderColor == Color.primary.opacity(0.10) ? .primary : borderColor)
                    .frame(width: 28, height: 28)
                    .background(Circle().stroke(borderColor, lineWidth: 1.5))

                Text(text)
                    .font(.body)
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                if isRevealed && isCorrectOption {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                } else if isRevealed && isSelected && !isCorrectOption {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.red)
                }
            }
            .padding(12)
            .background(fillColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: isSelected || (isRevealed && isCorrectOption) ? 1.5 : 0.7)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct AnswerCardSheetView: View {
    let questions: [QuestionItem]
    let selections: [String: Set<String>]
    let currentIndex: Int
    let isMockExam: Bool
    let onSelect: (Int) -> Void
    let onSubmitExam: () -> Void
    let onClose: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(0..<questions.count, id: \.self) { idx in
                        cellButton(index: idx, question: questions[idx])
                    }
                }
                .padding(16)
            }
            .navigationTitle("答题卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(content: { cardToolbar })
        }
        .navigationViewStyle(.stack)
    }

    private func cellButton(index idx: Int, question q: QuestionItem) -> some View {
        let sel = selections[q.qid] ?? []
        let isCur = idx == currentIndex
        let bg: Color = sel.isEmpty
            ? Color(.tertiarySystemFill)
            : (q.isUserSelectionCorrect(sel) ? Color.green.opacity(0.22) : Color.red.opacity(0.22))

        return Button {
            onSelect(idx)
        } label: {
            Text("\(idx + 1)")
                .font(isCur ? .subheadline.monospacedDigit().bold() : .subheadline.monospacedDigit())
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isCur ? Color.accentColor : Color.clear, lineWidth: 2)
                )
        }
    }

    @ToolbarContentBuilder
    private var cardToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            if isMockExam {
                Button("交卷", action: onSubmitExam)
                    .font(.body.weight(.semibold))
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("关闭", action: onClose)
        }
    }
}
