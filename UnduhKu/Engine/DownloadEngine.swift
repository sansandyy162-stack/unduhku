import Foundation
import UIKit
import UserNotifications

enum SegmentError: Error {
    case rangeNotSupported
    case http(Int)
    case cancelled
}

/// Satu koneksi unduh untuk satu segmen file. Menulis langsung ke file part.
final class SegmentTask: NSObject, URLSessionDataDelegate {
    let itemID: UUID
    let segmentIndex: Int
    private let partURL: URL
    private var handle: FileHandle?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private(set) var downloaded: Int64
    private let expectsRange: Bool
    private let restartOnFullResponse: Bool
    var onProgress: ((Int64) -> Void)?
    var onFinish: ((Error?) -> Void)?
    private var finished = false

    init(itemID: UUID, segmentIndex: Int, partURL: URL, alreadyDownloaded: Int64,
         expectsRange: Bool, restartOnFullResponse: Bool) {
        self.itemID = itemID
        self.segmentIndex = segmentIndex
        self.partURL = partURL
        self.downloaded = alreadyDownloaded
        self.expectsRange = expectsRange
        self.restartOnFullResponse = restartOnFullResponse
    }

    func start(request: URLRequest) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 6
        config.httpMaximumConnectionsPerHost = 16
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        task = session?.dataTask(with: request)
        task?.resume()
    }

    func cancel() {
        task?.cancel()
        session?.invalidateAndCancel()
    }

    private func openHandle(truncate: Bool) {
        let fm = FileManager.default
        try? fm.createDirectory(at: partURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if truncate || !fm.fileExists(atPath: partURL.path) {
            fm.createFile(atPath: partURL.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: partURL)
        if truncate {
            try? handle?.truncate(atOffset: 0)
            downloaded = 0
        } else {
            _ = try? handle?.seekToEnd()
        }
    }

    private func finish(_ error: Error?) {
        guard !finished else { return }
        finished = true
        try? handle?.close()
        session?.finishTasksAndInvalidate()
        onFinish?(error)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.allow); return
        }
        if http.statusCode == 206 {
            openHandle(truncate: false)
            completionHandler(.allow)
        } else if (200...299).contains(http.statusCode) {
            if expectsRange {
                // Server mengabaikan Range padahal kita butuh segmen persis.
                completionHandler(.cancel)
                finish(SegmentError.rangeNotSupported)
            } else {
                // Satu koneksi: respons penuh. Bila kita sudah punya data
                // (resume gagal), mulai dari nol agar file tidak rusak.
                openHandle(truncate: restartOnFullResponse && downloaded > 0)
                if restartOnFullResponse { onProgress?(downloaded) }
                completionHandler(.allow)
            }
        } else {
            completionHandler(.cancel)
            finish(SegmentError.http(http.statusCode))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if handle == nil { openHandle(truncate: false) }
        try? handle?.write(contentsOf: data)
        downloaded += Int64(data.count)
        onProgress?(downloaded)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error as NSError?, error.code == NSURLErrorCancelled {
            finish(SegmentError.cancelled)
        } else {
            finish(error)
        }
    }
}

@MainActor
final class DownloadEngine: ObservableObject {
    static let shared = DownloadEngine()

    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var speeds: [UUID: Double] = [:]

    private var segmentTasks: [UUID: [SegmentTask]] = [:]
    private var lastBytes: [UUID: Int64] = [:]
    private var speedTimer: Timer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private var connectionsPerFile: Int {
        let v = UserDefaults.standard.integer(forKey: "connectionsPerFile")
        return v == 0 ? 4 : min(8, max(1, v))
    }
    private var maxConcurrent: Int {
        let v = UserDefaults.standard.integer(forKey: "maxConcurrent")
        return v == 0 ? 3 : min(5, max(1, v))
    }

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    var downloadFolderURL: URL { documentsURL.appendingPathComponent("Unduhan", isDirectory: true) }
    private var partsRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("parts", isDirectory: true)
    }
    private var stateURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("downloads.json")
    }
    private func partURL(itemID: UUID, segment: Int) -> URL {
        partsRoot.appendingPathComponent(itemID.uuidString)
            .appendingPathComponent("seg\(segment).part")
    }

    private init() {
        loadState()
        requestNotificationPermission()
    }

    // MARK: - API publik

    func add(urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme,
              ["http", "https"].contains(scheme.lowercased()) else { return }
        var item = DownloadItem(urlString: trimmed, fileName: DownloadLogic.fileName(from: url))
        item.status = .queued
        items.insert(item, at: 0)
        persist()
        pumpQueue()
    }

    func pause(_ id: UUID) {
        guard let idx = index(of: id), items[idx].isActive || items[idx].status == .queued else { return }
        cancelTasks(id)
        items[idx].status = .paused
        speeds[id] = nil
        persist()
        pumpQueue()
        updateBackgroundTask()
    }

    func resume(_ id: UUID) {
        guard let idx = index(of: id),
              [.paused, .failed, .cancelled].contains(items[idx].status) else { return }
        items[idx].status = .queued
        items[idx].errorMessage = nil
        persist()
        pumpQueue()
    }

    func cancel(_ id: UUID) {
        guard let idx = index(of: id) else { return }
        cancelTasks(id)
        items[idx].status = .cancelled
        speeds[id] = nil
        persist()
        pumpQueue()
        updateBackgroundTask()
    }

    func remove(_ id: UUID, deleteFile: Bool) {
        cancelTasks(id)
        if let idx = index(of: id) {
            if deleteFile, let rel = items[idx].destinationPath {
                try? FileManager.default.removeItem(at: documentsURL.appendingPathComponent(rel))
            }
            items.remove(at: idx)
        }
        try? FileManager.default.removeItem(at: partsRoot.appendingPathComponent(id.uuidString))
        speeds[id] = nil
        persist()
        pumpQueue()
        updateBackgroundTask()
    }

    // MARK: - Antrean

    private func index(of id: UUID) -> Int? { items.firstIndex { $0.id == id } }
    private var activeCount: Int { items.filter { $0.isActive }.count }

    private func pumpQueue() {
        var slots = maxConcurrent - activeCount
        guard slots > 0 else { return }
        for item in items.reversed() where item.status == .queued {
            if slots <= 0 { break }
            slots -= 1
            start(item.id)
        }
        updateBackgroundTask()
        startSpeedTimerIfNeeded()
    }

    private func start(_ id: UUID) {
        guard let idx = index(of: id) else { return }
        if items[idx].segments.isEmpty {
            items[idx].status = .probing
            persist()
            Task { await probeAndStart(id) }
        } else {
            beginSegments(id)
        }
    }

    // MARK: - Probe server

    private func probeAndStart(_ id: UUID) async {
        guard let idx = index(of: id), let url = URL(string: items[idx].urlString) else { return }
        var total: Int64 = 0
        var supportsRange = false
        var fileName = items[idx].fileName
        var finalURL = url

        // 1) HEAD
        var head = URLRequest(url: url)
        head.httpMethod = "HEAD"
        head.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        if let (data, response) = try? await URLSession.shared.data(for: head),
           let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
            _ = data
            finalURL = http.url ?? url
            if let len = http.value(forHTTPHeaderField: "Content-Length"), let v = Int64(len) { total = v }
            if http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased().contains("bytes") == true {
                supportsRange = true
            }
            if let name = DownloadLogic.fileName(fromContentDisposition: http.value(forHTTPHeaderField: "Content-Disposition")) {
                fileName = name
            }
        }

        // 2) Bila belum yakin soal Range/ukuran, uji GET Range 0-0.
        if total == 0 || !supportsRange {
            var req = URLRequest(url: finalURL)
            req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
            if let (_, response) = try? await URLSession.shared.data(for: req),
               let http = response as? HTTPURLResponse {
                finalURL = http.url ?? finalURL
                if http.statusCode == 206 {
                    supportsRange = true
                    if let cr = http.value(forHTTPHeaderField: "Content-Range"),
                       let slash = cr.lastIndex(of: "/"),
                       let v = Int64(cr[cr.index(after: slash)...]) { total = v }
                } else if (200...299).contains(http.statusCode), total == 0,
                          let len = http.value(forHTTPHeaderField: "Content-Length"),
                          let v = Int64(len) {
                    total = v
                }
                if let name = DownloadLogic.fileName(fromContentDisposition: http.value(forHTTPHeaderField: "Content-Disposition")) {
                    fileName = name
                }
            }
        }

        guard let i2 = index(of: id), items[i2].status == .probing else { return }
        items[i2].urlString = finalURL.absoluteString
        items[i2].fileName = fileName
        items[i2].totalBytes = total
        items[i2].supportsRange = supportsRange
        if supportsRange && total > 0 {
            let ranges = DownloadLogic.planSegments(total: total, connections: connectionsPerFile)
            items[i2].segments = ranges.map { SegmentState(index: $0.index, start: $0.start, end: $0.end) }
        } else {
            items[i2].segments = [SegmentState(index: 0, start: 0, end: total > 0 ? total - 1 : -1)]
        }
        persist()
        beginSegments(id)
    }

    // MARK: - Unduh segmen

    private func beginSegments(_ id: UUID) {
        guard let idx = index(of: id), let url = URL(string: items[idx].urlString) else { return }
        // Sinkronkan progres dari ukuran file part di disk (resume akurat).
        for s in items[idx].segments.indices {
            let p = partURL(itemID: id, segment: items[idx].segments[s].index)
            if let size = (try? FileManager.default.attributesOfItem(atPath: p.path))?[.size] as? NSNumber {
                items[idx].segments[s].downloaded = min(size.int64Value,
                    items[idx].segments[s].length > 0 ? items[idx].segments[s].length : size.int64Value)
            }
        }
        items[idx].status = .downloading
        items[idx].errorMessage = nil
        persist()
        updateBackgroundTask()
        startSpeedTimerIfNeeded()

        let item = items[idx]
        let segmented = item.segments.count > 1
        var tasks: [SegmentTask] = []
        for segment in item.segments where !segment.isComplete {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
            let from = segment.start + segment.downloaded
            if segmented || segment.downloaded > 0 {
                if segment.end >= 0 {
                    request.setValue("bytes=\(from)-\(segment.end)", forHTTPHeaderField: "Range")
                } else {
                    request.setValue("bytes=\(from)-", forHTTPHeaderField: "Range")
                }
            }
            let task = SegmentTask(itemID: id, segmentIndex: segment.index,
                                   partURL: partURL(itemID: id, segment: segment.index),
                                   alreadyDownloaded: segment.downloaded,
                                   expectsRange: segmented,
                                   restartOnFullResponse: !segmented)
            task.onProgress = { [weak self] downloaded in
                DispatchQueue.main.async {
                    guard let self, let i = self.index(of: id),
                          let s = self.items[i].segments.firstIndex(where: { $0.index == segment.index })
                    else { return }
                    self.items[i].segments[s].downloaded = downloaded
                }
            }
            task.onFinish = { [weak self] error in
                DispatchQueue.main.async { self?.segmentFinished(id: id, segment: segment.index, error: error) }
            }
            tasks.append(task)
            task.start(request: request)
        }
        segmentTasks[id] = tasks
        if tasks.isEmpty { merge(id) }
    }

    private func segmentFinished(id: UUID, segment: Int, error: Error?) {
        guard let idx = index(of: id) else { return }
        // Abaikan callback dari tugas yang sudah dijeda/dibatalkan.
        guard items[idx].status == .downloading else { return }

        if let segError = error as? SegmentError {
            switch segError {
            case .cancelled:
                return
            case .rangeNotSupported:
                // Fallback: satu koneksi dari awal.
                cancelTasks(id)
                try? FileManager.default.removeItem(at: partsRoot.appendingPathComponent(id.uuidString))
                items[idx].supportsRange = false
                let total = items[idx].totalBytes
                items[idx].segments = [SegmentState(index: 0, start: 0, end: total > 0 ? total - 1 : -1)]
                persist()
                beginSegments(id)
                return
            case .http(let code):
                fail(id, message: "Server menjawab HTTP \(code).")
                return
            }
        }
        if let error {
            fail(id, message: error.localizedDescription)
            return
        }
        // Segmen ini selesai; cek apakah semua selesai.
        if items[idx].segments.allSatisfy({ $0.isComplete || items[idx].totalBytes == 0 }) {
            // Untuk ukuran tak diketahui, satu segmen selesai = unduhan selesai.
            let allDone = items[idx].totalBytes == 0 || items[idx].segments.allSatisfy { $0.isComplete }
            if allDone { merge(id) }
        }
        persist()
    }

    private func fail(_ id: UUID, message: String) {
        guard let idx = index(of: id) else { return }
        cancelTasks(id)
        items[idx].status = .failed
        items[idx].errorMessage = message
        speeds[id] = nil
        persist()
        notify(title: "Unduhan gagal", body: "\(items[idx].fileName): \(message)")
        pumpQueue()
        updateBackgroundTask()
    }

    private func merge(_ id: UUID) {
        guard let idx = index(of: id) else { return }
        items[idx].status = .merging
        persist()
        let item = items[idx]
        let folder = downloadFolderURL
        let parts = item.segments.sorted { $0.index < $1.index }
            .map { partURL(itemID: id, segment: $0.index) }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var resultPath: String?
            var failure: String?
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                let name = DownloadLogic.uniqueFileName(item.fileName, existing: existing)
                let dest = folder.appendingPathComponent(name)
                FileManager.default.createFile(atPath: dest.path, contents: nil)
                let out = try FileHandle(forWritingTo: dest)
                for part in parts {
                    if let data = try? Data(contentsOf: part) {
                        try out.write(contentsOf: data)
                    }
                }
                try out.close()
                resultPath = "Unduhan/\(name)"
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self, let i = self.index(of: id) else { return }
                if let resultPath {
                    self.items[i].status = .completed
                    self.items[i].destinationPath = resultPath
                    if self.items[i].totalBytes == 0 {
                        self.items[i].totalBytes = self.items[i].downloadedBytes
                    }
                    try? FileManager.default.removeItem(at: self.partsRoot.appendingPathComponent(id.uuidString))
                    self.notify(title: "Unduhan selesai", body: self.items[i].fileName)
                } else {
                    self.items[i].status = .failed
                    self.items[i].errorMessage = failure ?? "Gagal menggabungkan file."
                }
                self.speeds[id] = nil
                self.persist()
                self.pumpQueue()
                self.updateBackgroundTask()
            }
        }
    }

    private func cancelTasks(_ id: UUID) {
        segmentTasks[id]?.forEach { $0.cancel() }
        segmentTasks[id] = nil
    }

    // MARK: - Kecepatan, background, notifikasi

    private func startSpeedTimerIfNeeded() {
        guard speedTimer == nil else { return }
        speedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                var anyActive = false
                for item in self.items where item.status == .downloading {
                    anyActive = true
                    let prev = self.lastBytes[item.id] ?? item.downloadedBytes
                    self.speeds[item.id] = max(0, Double(item.downloadedBytes - prev))
                    self.lastBytes[item.id] = item.downloadedBytes
                }
                if !anyActive {
                    self.speedTimer?.invalidate()
                    self.speedTimer = nil
                    self.lastBytes = [:]
                }
                self.persistThrottled()
            }
        }
    }

    private var lastPersist = Date.distantPast
    private func persistThrottled() {
        if Date().timeIntervalSince(lastPersist) > 3 { persist() }
    }

    private func updateBackgroundTask() {
        let active = items.contains { $0.isActive }
        if active && backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "UnduhKu") { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.backgroundTask != .invalid else { return }
                    UIApplication.shared.endBackgroundTask(self.backgroundTask)
                    self.backgroundTask = .invalid
                }
            }
        } else if !active && backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - Persistensi

    private func persist() {
        lastPersist = Date()
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: stateURL),
              var decoded = try? JSONDecoder().decode([DownloadItem].self, from: data) else { return }
        for i in decoded.indices where decoded[i].isActive || decoded[i].status == .queued {
            decoded[i].status = .paused // aplikasi sempat tertutup; lanjutkan manual
        }
        items = decoded
    }
}
