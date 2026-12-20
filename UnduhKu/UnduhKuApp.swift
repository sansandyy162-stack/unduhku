import SwiftUI

@main
struct UnduhKuApp: App {
    @StateObject private var engine = DownloadEngine.shared
    @AppStorage("theme") private var theme = "system"

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(engine)
                .preferredColorScheme(theme == "dark" ? .dark : theme == "light" ? .light : nil)
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            DownloadsView()
                .tabItem { Label("Unduhan", systemImage: "arrow.down.circle") }
            BrowserView()
                .tabItem { Label("Browser", systemImage: "safari") }
            FilesView()
                .tabItem { Label("File", systemImage: "folder") }
            SettingsView()
                .tabItem { Label("Pengaturan", systemImage: "gearshape") }
        }
    }
}
