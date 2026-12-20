import SwiftUI
import AVKit
import QuickLook
import ZIPFoundation

struct FileEntry: Identifiable {
    let url: URL
    let isDirectory: Bool
    let size: Int64
    let modified: Date
    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

enum FileSort: String, CaseIterable {
    case name = "Nama", size = "Ukuran", date = "Tanggal"
}

struct FilesView: View {
    @State private var path: [URL] = []
    var body: some View {
        NavigationStack(path: $path) {
            FolderView(folder: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
                       title: "File")
                .navigationDestination(for: URL.self) { url in
                    FolderView(folder: url, title: url.lastPathComponent)
                }
        }
    }
}

struct FolderView: View {
    let folder: URL
    let title: String
    @State private var entries: [FileEntry] = []
    @State private var search = ""
    @State private var sort: FileSort = .name
    @State private var previewURL: URL?
    @State private var playerURL: IdentifiedURL?
    @State private var imageURL: IdentifiedURL?
    @State private var shareURL: IdentifiedURL?
    @State private var renameTarget: FileEntry?
    @State private var renameText = ""
    @State private var moveTarget: FileEntry?
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var message: String?

    private var filtered: [FileEntry] {
        var list = search.isEmpty ? entries
            : entries.filter { $0.name.localizedCaseInsensitiveContains(search) }
        switch sort {
        case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .size: list.sort { $0.size > $1.size }
        case .date: list.sort { $0.modified > $1.modified }
        }
        // Folder selalu di atas.
        return list.sorted { $0.isDirectory && !$1.isDirectory }
    }

    var body: some View {
        List {
            ForEach(filtered) { entry in
                row(entry)
            }
            .onDelete { offsets in
                for i in offsets { try? FileManager.default.removeItem(at: filtered[i].url) }
                reload()
            }
        }
        .searchable(text: $search, prompt: "Cari file")
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showNewFolder = true } label: {
                        Label("Folder baru", systemImage: "folder.badge.plus")
                    }
                    Menu("Urutkan") {
                        ForEach(FileSort.allCases, id: \.self) { s in
                            Button {
                                sort = s
                            } label: {
                                if sort == s { Label(s.rawValue, systemImage: "checkmark") }
                                else { Text(s.rawValue) }
                            }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .onAppear { reload() }
        .refreshable { reload() }
        .quickLookPreview($previewURL)
        .sheet(item: $playerURL) { item in
            VideoPlayer(player: AVPlayer(url: item.url)).ignoresSafeArea()
        }
        .sheet(item: $imageURL) { item in
            if let img = UIImage(contentsOfFile: item.url.path) {
                Image(uiImage: img).resizable().scaledToFit().padding()
            }
        }
        .sheet(item: $shareURL) { item in ShareSheet(items: [item.url]) }
        .sheet(item: $moveTarget) { entry in
            MovePicker(entry: entry) { dest in
                let target = dest.appendingPathComponent(entry.name)
                try? FileManager.default.moveItem(at: entry.url, to: target)
                moveTarget = nil
                reload()
            }
        }
        .alert("Ganti nama", isPresented: Binding(
            get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("Nama baru", text: $renameText)
            Button("Simpan") {
                if let target = renameTarget, !renameText.isEmpty {
                    let dest = target.url.deletingLastPathComponent()
                        .appendingPathComponent(DownloadLogic.sanitize(renameText))
                    try? FileManager.default.moveItem(at: target.url, to: dest)
                }
                renameTarget = nil
                reload()
            }
            Button("Batal", role: .cancel) { renameTarget = nil }
        }
        .alert("Folder baru", isPresented: $showNewFolder) {
            TextField("Nama folder", text: $newFolderName)
            Button("Buat") {
                if !newFolderName.isEmpty {
                    try? FileManager.default.createDirectory(
                        at: folder.appendingPathComponent(DownloadLogic.sanitize(newFolderName)),
                        withIntermediateDirectories: true)
                }
                newFolderName = ""
                reload()
            }
            Button("Batal", role: .cancel) { newFolderName = "" }
        }
        .alert("Info", isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    @ViewBuilder
    private func row(_ entry: FileEntry) -> some View {
        Group {
            if entry.isDirectory {
                NavigationLink(value: entry.url) { rowContent(entry) }
            } else {
                rowContent(entry)
                    .contentShape(Rectangle())
                    .onTapGesture { open(entry) }
            }
        }
        .contextMenu {
            if !entry.isDirectory {
                Button { open(entry) } label: { Label("Buka", systemImage: "eye") }
                if entry.url.pathExtension.lowercased() == "zip" {
                    Button { unzip(entry) } label: { Label("Ekstrak ZIP", systemImage: "archivebox") }
                }
                Button { shareURL = IdentifiedURL(url: entry.url) } label: { Label("Bagikan", systemImage: "square.and.arrow.up") }
            }
            Button {
                renameText = entry.name
                renameTarget = entry
            } label: { Label("Ganti nama", systemImage: "pencil") }
            Button { moveTarget = entry } label: { Label("Pindah", systemImage: "folder") }
            Button(role: .destructive) {
                try? FileManager.default.removeItem(at: entry.url)
                reload()
            } label: { Label("Hapus", systemImage: "trash") }
        }
    }

    private func rowContent(_ entry: FileEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(for: entry))
                .font(.title3).foregroundStyle(.blue).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(1)
                if !entry.isDirectory {
                    Text(DownloadLogic.formatBytes(entry.size))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private func icon(for entry: FileEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        switch entry.url.pathExtension.lowercased() {
        case "mp4", "mkv", "mov", "avi", "webm": return "film"
        case "mp3", "m4a", "wav", "flac", "ogg": return "music.note"
        case "jpg", "jpeg", "png", "gif", "webp", "heic": return "photo"
        case "zip", "rar", "7z", "tar", "gz": return "archivebox"
        case "pdf": return "doc.richtext"
        default: return "doc"
        }
    }

    private func open(_ entry: FileEntry) {
        if entry.isDirectory { return } // folder dibuka via NavigationLink
        switch entry.url.pathExtension.lowercased() {
        case "mp4", "mov", "m4v", "mp3", "m4a", "wav":
            playerURL = IdentifiedURL(url: entry.url)
        case "jpg", "jpeg", "png", "gif", "webp", "heic":
            imageURL = IdentifiedURL(url: entry.url)
        default:
            previewURL = entry.url
        }
    }

    private func unzip(_ entry: FileEntry) {
        let dest = folder.appendingPathComponent(
            (entry.name as NSString).deletingPathExtension, isDirectory: true)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
                try FileManager.default.unzipItem(at: entry.url, to: dest)
                DispatchQueue.main.async {
                    message = "ZIP berhasil diekstrak ke folder \(dest.lastPathComponent)."
                    reload()
                }
            } catch {
                DispatchQueue.main.async { message = "Gagal ekstrak: \(error.localizedDescription)" }
            }
        }
    }

    private func reload() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])) ?? []
        entries = urls.map { url in
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            return FileEntry(url: url, isDirectory: v?.isDirectory ?? false,
                             size: Int64(v?.fileSize ?? 0),
                             modified: v?.contentModificationDate ?? .distantPast)
        }
    }
}

struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct MovePicker: View {
    let entry: FileEntry
    var onPick: (URL) -> Void
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List(allFolders(), id: \.path) { folder in
                Button(folder.lastPathComponent.isEmpty ? "Documents" : folder.lastPathComponent) {
                    onPick(folder)
                    dismiss()
                }
            }
            .navigationTitle("Pindah ke…")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
            }
        }
    }

    private func allFolders() -> [URL] {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var result = [root]
        if let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let url as URL in enumerator {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    result.append(url)
                }
            }
        }
        return result
    }
}
