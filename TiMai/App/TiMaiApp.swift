import SwiftUI

@main
struct TiMaiApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(appState)
                .environmentObject(appState.settings)
                .onOpenURL { url in
                    appState.handleIncomingURL(url)
                }
        }
    }
}

struct RootTabView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var pipManager = PiPManager.shared

    var body: some View {
        ZStack(alignment: .top) {
            // In-bounds PiP host layer mounted strictly only while user-initiated PiP session is active
            if pipManager.isSessionPrepared {
                PiPHostLayerView(manager: pipManager)
                    .frame(width: 160, height: 60)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            TabView(selection: $appState.selectedTab) {
                SearchTabView()
                    .tabItem {
                        Label("搜题", systemImage: "magnifyingglass")
                    }
                    .tag(0)

                LibraryTabView()
                    .tabItem {
                        Label("题库", systemImage: "books.vertical")
                    }
                    .tag(1)

                SettingsTabView()
                    .tabItem {
                        Label("设置", systemImage: "gearshape")
                    }
                    .tag(2)
            }

            if let msg = appState.toastMessage {
                ToastBanner(message: msg, isError: appState.toastIsError)
                    .padding(.top, 8)
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(999)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: appState.toastMessage)
        .sheet(isPresented: $appState.showImportConfirmSheet) {
            ImportConfirmSheet()
                .environmentObject(appState)
        }
        .alert("检测到题脉备份文件", isPresented: $appState.showRestoreConfirmAlert) {
            Button("恢复并合并") {
                appState.commitPendingBackupRestore()
            }
            Button("取消", role: .cancel) {
                appState.pendingBackupArchive = nil
            }
        } message: {
            if let archive = appState.pendingBackupArchive {
                Text("包含 \(archive.banks.count) 个题库，恢复后将写入本地 SQLite（同 ID 题库会更新）。")
            }
        }
    }
}
