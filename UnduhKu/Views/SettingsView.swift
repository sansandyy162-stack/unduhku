import SwiftUI

struct SettingsView: View {
    @AppStorage("connectionsPerFile") private var connections = 4
    @AppStorage("maxConcurrent") private var maxConcurrent = 3
    @AppStorage("theme") private var theme = "system"

    var body: some View {
        NavigationStack {
            Form {
                Section("Unduhan") {
                    Stepper("Koneksi per file: \(connections)", value: $connections, in: 1...8)
                    Stepper("Unduhan bersamaan: \(maxConcurrent)", value: $maxConcurrent, in: 1...5)
                    Text("Koneksi per file hanya berlaku untuk server yang mendukung Range. Perubahan berlaku untuk unduhan baru.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Tampilan") {
                    Picker("Tema", selection: $theme) {
                        Text("Sistem").tag("system")
                        Text("Terang").tag("light")
                        Text("Gelap").tag("dark")
                    }
                }
                Section("Tentang") {
                    LabeledContent("Aplikasi", value: "UnduhKu")
                    LabeledContent("Versi", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
                    Text("Download manager multi-koneksi untuk iOS. File tersimpan di folder Unduhan dan terlihat di aplikasi Files.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Pengaturan")
        }
    }
}
