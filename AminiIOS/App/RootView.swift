import SwiftUI

@MainActor
struct RootView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var appLockStore: AppLockStore
    @EnvironmentObject private var bottomActionSheetPresenter: BottomActionSheetPresenter

    var body: some View {
        Group {
            if appLockStore.state.isLocked {
                AppLockView()
            } else if container.isRestoringSession {
                SplashView()
            } else if container.isAuthenticated {
                MainTabView()
            } else {
                AuthView(viewModel: container.makeAuthViewModel())
            }
        }
        .animation(.easeInOut(duration: 0.2), value: container.isAuthenticated)
        .animation(.easeInOut(duration: 0.2), value: appLockStore.state.isLocked)
        .overlay {
            BottomActionSheetOverlay(presenter: bottomActionSheetPresenter)
        }
    }
}

private struct SplashView: View {
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(.tint)
                Text("Amini")
                    .font(.largeTitle.weight(.semibold))
                ProgressView()
            }
        }
    }
}

private enum MainTab: Hashable {
    case chats
    case settings

    var title: String {
        switch self {
        case .chats: return "Чаты"
        case .settings: return "Настройки"
        }
    }

    var systemImage: String {
        switch self {
        case .chats: return "bubble.left.and.bubble.right"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
private struct MainTabView: View {
    @EnvironmentObject private var container: AppContainer
    @State private var selectedTab: MainTab = .chats
    @State private var loadedTabs: Set<MainTab> = [.chats]
    @State private var chatPath = NavigationPath()

    private var selection: Binding<MainTab> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                selectedTab = newValue
                loadedTabs.insert(newValue)
            }
        )
    }

    var body: some View {
        customTabView
    }

    private var customTabView: some View {
        ZStack {
            if loadedTabs.contains(.chats) {
                ChatListView(viewModel: container.makeChatListViewModel(), path: $chatPath)
                    .opacity(selectedTab == .chats ? 1 : 0)
                    .allowsHitTesting(selectedTab == .chats)
                    .accessibilityHidden(selectedTab != .chats)
                    .zIndex(selectedTab == .chats ? 1 : 0)
            }

            if loadedTabs.contains(.settings) {
                NavigationStack {
                    SettingsView(viewModel: container.makeSettingsViewModel())
                }
                .opacity(selectedTab == .settings ? 1 : 0)
                .allowsHitTesting(selectedTab == .settings)
                .accessibilityHidden(selectedTab != .settings)
                .zIndex(selectedTab == .settings ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isTabBarVisible {
                LiquidGlassTabBar(
                    items: [.chats, .settings],
                    selection: selection,
                    title: { $0.title },
                    systemImage: { $0.systemImage }
                )
                .padding(.horizontal, BottomEdgeLayout.inset)
                .frame(maxWidth: 430)
                .padding(.bottom, BottomEdgeLayout.inset)
                .transition(.opacity)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .animation(.easeInOut(duration: 0.18), value: isTabBarVisible)
    }

    private var isTabBarVisible: Bool {
        selectedTab == .settings || chatPath.isEmpty
    }
}
