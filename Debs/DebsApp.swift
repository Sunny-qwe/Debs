import SwiftUI

@main
struct DebsApp: App {
    @StateObject private var store = RepoStore()
    var body: some Scene {
        WindowGroup {
            TabView {
                SourcesView()
                    .tabItem { Label("越狱源", systemImage: "shippingbox.fill") }
                DebToolView()
                    .tabItem { Label("Debs", systemImage: "hammer.fill") }
                FilesView()
                    .tabItem { Label("管理文件", systemImage: "folder.fill") }
            }
            .environmentObject(store)
        }
    }
}
