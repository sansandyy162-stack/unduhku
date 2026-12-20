import SwiftUI
import UIKit

struct DownloadsView: View {
    @EnvironmentObject var engine: DownloadEngine
    @State private var showAdd = false
    @State private var urlText = ""

    var body: some View {
        NavigationStack {
            Group {
                if engine.items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 52)).foregroundStyle(.secondary)
                        Text("Belum ada unduhan").font(.headline)
                        Text("Ketuk + untuk menambah URL, atau unduh dari tab Browser.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }.padding()
                } else {
                    List {
                        ForEach(engine.items) { item in
                            DownloadRow(item: item, speed: engine.speeds[item.id] ?? 0)
                        }
                    }
                }
            }
            .navigationTitle("Unduhan")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAdd) {
                NavigationStack {
                    Form {
                        Section("URL file") {
                            TextField("https://contoh.com/file.zip", text: $urlText)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Tempel dari clipboard") {
                                if let s = UIPasteboard.general.string { urlText = s }
                            }
                        }
                    }
                    .navigationTitle("Tambah Unduhan")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Batal") { showAdd = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Unduh") {
                                engine.add(urlString: urlText)
                                urlText = ""
                                showAdd = false
                            }.disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }
}

struct DownloadRow: View {
    @EnvironmentObject var engine: DownloadEngine
    let item: DownloadItem
    let speed: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.fileName).font(.subheadline).fontWeight(.semibold).lineLimit(2)
            if item.totalBytes > 0 {
                ProgressView(value: item.progress)
            } else if item.status == .downloading || item.status == .probing {
                ProgressView()
            }
            HStack(spacing: 8) {
                Text(item.status.label)
                if item.totalBytes > 0 {
                    Text("\(DownloadLogic.formatBytes(item.downloadedBytes)) / \(DownloadLogic.formatBytes(item.totalBytes))")
                    Text("\(Int(item.progress * 100))%")
                } else if item.downloadedBytes > 0 {
                    Text(DownloadLogic.formatBytes(item.downloadedBytes))
                }
                if item.status == .downloading {
                    Text(DownloadLogic.formatSpeed(speed))
                    if item.totalBytes > 0 {
                        Text("ETA \(DownloadLogic.formatETA(remainingBytes: item.totalBytes - item.downloadedBytes, bytesPerSecond: speed))")
                    }
                    if item.segments.count > 1 {
                        Text("\(item.segments.count) koneksi")
                    }
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if let err = item.errorMessage, item.status == .failed {
                Text(err).font(.caption).foregroundStyle(.red)
            }
            HStack(spacing: 14) {
                if item.isActive {
                    Button("Jeda") { engine.pause(item.id) }
                    Button("Batal", role: .destructive) { engine.cancel(item.id) }
                } else if [.paused, .failed, .cancelled, .queued].contains(item.status) {
                    Button(item.downloadedBytes > 0 ? "Lanjutkan" : "Mulai") { engine.resume(item.id) }
                    if item.status != .queued {
                        Button("Batal", role: .destructive) { engine.cancel(item.id) }
                    }
                }
                Spacer()
                Button(role: .destructive) {
                    engine.remove(item.id, deleteFile: false)
                } label: { Image(systemName: "trash") }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }
}
