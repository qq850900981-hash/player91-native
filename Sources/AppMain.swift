import SwiftUI

@main
struct Video91App: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var searchVM = SearchVM()
    @State private var selectedTab = 0

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                FeedView(onOpenSearch: { selectedTab = 1 })
                    .tabItem { Label("首页", systemImage: "house.fill") }
                    .tag(0)
                SearchView(vm: searchVM)
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                    .tag(1)
                HistoryView()
                    .tabItem { Label("记录", systemImage: "clock.fill") }
                    .tag(2)
            }
            .tint(.white)
            .toolbarBackground(Color.black, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .preferredColorScheme(.dark)
        }
    }
}
