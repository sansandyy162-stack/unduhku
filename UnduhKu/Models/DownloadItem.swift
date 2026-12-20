import Foundation

enum DownloadStatus: String, Codable {
    case queued, probing, downloading, paused, merging, completed, failed, cancelled

    var label: String {
        switch self {
        case .queued: return "Antre"
        case .probing: return "Memeriksa server…"
        case .downloading: return "Mengunduh"
        case .paused: return "Dijeda"
        case .merging: return "Menggabungkan…"
        case .completed: return "Selesai"
        case .failed: return "Gagal"
        case .cancelled: return "Dibatalkan"
        }
    }
}

struct SegmentState: Codable, Identifiable {
    var index: Int
    var start: Int64
    var end: Int64 // inklusif; -1 bila ukuran total tidak diketahui (satu koneksi)
    var downloaded: Int64 = 0
    var id: Int { index }
    var length: Int64 { end >= start ? end - start + 1 : 0 }
    var isComplete: Bool { end >= start && downloaded >= length }
}

struct DownloadItem: Codable, Identifiable {
    var id: UUID = UUID()
    var urlString: String
    var fileName: String
    var totalBytes: Int64 = 0 // 0 = belum diketahui
    var segments: [SegmentState] = []
    var status: DownloadStatus = .queued
    var errorMessage: String? = nil
    var createdAt: Date = Date()
    var destinationPath: String? = nil // path relatif terhadap Documents
    var supportsRange: Bool = false

    var downloadedBytes: Int64 { segments.reduce(0) { $0 + $1.downloaded } }
    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(downloadedBytes) / Double(totalBytes))
    }
    var isActive: Bool { status == .downloading || status == .probing || status == .merging }
}
