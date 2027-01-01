import SwiftUI

@main
struct Video91App: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var homeVM = HomeVM()
    @StateObject private var searchVM = SearchVM()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView {
                HomeView(vm: homeVM)
                    .tabItem { Label("首页", systemImage: "square.grid.2x2.fill") }
                SearchView(vm: searchVM)
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                HistoryView()
                    .tabItem { Label("观看记录", systemImage: "clock.fill") }
            }
            .tint(AppTheme.accent)
            .preferredColorScheme(.dark)
        }
    }
}
