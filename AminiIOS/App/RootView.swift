import SwiftUI

@MainActor
struct RootView: View {
    @EnvironmentObject private var container: AppContainer

    var body: some View {
        Group {
            if container.isRestoringSession {
                SplashView()
            } else if container.isAuthenticated {
                MainTabView()
            } else {
                AuthView(viewModel: container.makeAuthViewModel())
            }
        }
        .animation(.easeInOut(duration: 0.2), value: container.isAuthenticated)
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

@MainActor
private struct MainTabView: View {
    @EnvironmentObject private var container: AppContainer

    var body: some View {
        TabView {
            ChatListView(viewModel: container.makeChatListViewModel())
            .tabItem {
                Label("Чаты", systemImage: "bubble.left.and.bubble.right")
            }

            NavigationStack {
                SettingsView(viewModel: container.makeSettingsViewModel())
            }
            .tabItem {
                Label("Настройки", systemImage: "gearshape")
            }
        }
    }
}
