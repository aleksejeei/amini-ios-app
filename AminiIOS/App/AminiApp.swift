import SwiftUI

@main
struct AminiApp: App {
    @StateObject private var container: AppContainer

    init() {
        LiquidGlassAppearance.configure()
        _container = StateObject(wrappedValue: AppContainer())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(container)
                .environmentObject(container.appLockStore)
                .environmentObject(container.bottomActionSheetPresenter)
                .task {
                    await container.bootstrap()
                }
        }
    }
}
