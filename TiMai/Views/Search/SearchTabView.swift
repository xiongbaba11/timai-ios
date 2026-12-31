import SwiftUI

struct SearchTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    @State private var query: String = ""
    @State private var showScopeSheet = false
    @State private var showCamera = false
    @State private var showPhotoSearch = false
    @State private var showScreenRec = false
    @State private var showShortcutGuide = false

    private var searchMatches: [SearchMatch] {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return [] }
        return appState.search(query: query, limit: max(settings.scanResultCount, 12))
    }

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 20) {
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        searchResultsSection
                    } else {
                        scopeHeaderBar
                        featureGridSection
                        recentBanksSection
                        offlineBadgeFooter
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("题脉")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "输入题干关键字（至少 2 个字）")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showScopeSheet = true
                    } label: {
                        Image(systemName: settings.selectedBankIDs.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityLabel("筛选搜题范围")
                }
            }
            .sheet(isPresented: $showScopeSheet) {
                SearchScopeSheet()
                    .environmentObject(appState)
                    .environmentObject(settings)
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraScanView()
                    .environmentObject(appState)
                    .environmentObject(settings)
            }
            .sheet(isPresented: $showPhotoSearch) {
                PhotoSearchView()
                    .environmentObject(appState)
                    .environmentObject(settings)
            }
            .sheet(isPresented: $showScreenRec) {
                ScreenRecognitionView()
                    .environmentObject(appState)
                    .environmentObject(settings)
            }
            .sheet(isPresented: $showShortcutGuide) {
                ShortcutGuideView()
                    .environmentObject(appState)
                    .environmentObject(settings)
            }
        }
        .navigationViewStyle(.stack)
    }

    private var scopeHeaderBar: some View {
        Button {
            showScopeSheet = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "scope")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.accentColor)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor.opacity(0.12), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("当前搜题范围")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("\(appState.scopeSummaryText) · 共 \(appState.totalIndexedQuestions) 题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                }

                Spacer()

                if appState.isIndexing {
                    ProgressView()
                        .scaleEffect(0.8)
                } else {
                    Text("切换")
                        .font(.subheadline)
                        .foregroundColor(.accentColor)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                }
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var featureGridSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("离线搜题方式")
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                FeatureTileButton(
                    icon: "camera.viewfinder",
                    title: "拍照扫描",
                    subtitle: "框选题目实时识别",
                    tint: .blue
                ) {
                    showCamera = true
                }

                FeatureTileButton(
                    icon: "photo.on.rectangle.angled",
                    title: "相册识图",
                    subtitle: "选取截图离线 OCR",
                    tint: .teal
                ) {
                    showPhotoSearch = true
                }

                FeatureTileButton(
                    icon: "pip.enter",
                    title: "录屏悬浮",
                    subtitle: "画中画实时出答案",
                    tint: .indigo
                ) {
                    showScreenRec = true
                }

                FeatureTileButton(
                    icon: "bolt.circle",
                    title: "快捷指令",
                    subtitle: "轻点背面一键查题",
                    tint: .orange
                ) {
                    showShortcutGuide = true
                }
            }
        }
    }

    private var recentBanksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("本地题库")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button("管理题库") {
                    appState.selectedTab = 1
                }
                .font(.footnote.weight(.medium))
            }
            .padding(.horizontal, 4)

            if appState.banks.isEmpty {
                EmptyStateCard(
                    systemImage: "books.vertical",
                    title: "还没有题库",
                    message: "导入 TXT / XLSX / CSV / JSON / DOCX 即可开始离线搜题与刷题。",
                    actionTitle: "去导入题库"
                ) {
                    appState.selectedTab = 1
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(appState.banks.prefix(5).enumerated()), id: \.element.id) { idx, bank in
                        NavigationLink {
                            BankDetailView(bank: bank)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: bank.bankType == .builtInSample ? "sparkles" : "doc.text.fill")
                                    .foregroundColor(.accentColor)
                                    .frame(width: 32, height: 32)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bank.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Text("\(bank.questionCount) 题 · \(bank.bankType.label)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(Color(.tertiaryLabel))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                        }
                        if idx < min(appState.banks.count, 5) - 1 {
                            Divider().padding(.leading, 58)
                        }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("范围：\(appState.scopeSummaryText)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button("切换范围") {
                    showScopeSheet = true
                }
                .font(.caption.weight(.semibold))
            }

            if query.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
                Text("请至少输入 2 个字符开始匹配。")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
            } else if searchMatches.isEmpty {
                EmptyStateCard(
                    systemImage: "magnifyingglass",
                    title: "未搜索到匹配题目",
                    message: "尝试缩短关键词、去掉标点，或扩大搜题范围。"
                )
                .padding(.top, 20)
            } else {
                Text("找到 \(searchMatches.count) 条最相关结果")
                    .font(.footnote.weight(.medium))
                    .foregroundColor(.secondary)
                ForEach(searchMatches) { match in
                    QuestionResultCard(match: match)
                }
            }
        }
    }

    private var offlineBadgeFooter: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield")
                .font(.caption)
            Text("纯原生离线 · 零广告 · 零追踪 · 全功能免费")
                .font(.caption)
        }
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}

private struct FeatureTileButton: View {
    let icon: String
    let title: String
    let subtitle: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 42, height: 42)
                    .background(tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
