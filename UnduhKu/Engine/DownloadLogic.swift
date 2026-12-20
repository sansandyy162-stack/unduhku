import Foundation

/// Logika murni (tanpa jaringan/UI) agar mudah diuji unit test.
enum DownloadLogic {

    struct SegmentRange: Equatable {
        let index: Int
        let start: Int64
        let end: Int64 // inklusif
        var length: Int64 { end - start + 1 }
    }

    /// Pecah `total` byte menjadi maksimal `connections` segmen yang berurutan.
    static func planSegments(total: Int64, connections: Int) -> [SegmentRange] {
        guard total > 0 else { return [] }
        let count = max(1, min(connections, Int(total)))
        let base = total / Int64(count)
        var result: [SegmentRange] = []
        var start: Int64 = 0
        for i in 0..<count {
            let end = (i == count - 1) ? total - 1 : start + base - 1
            result.append(SegmentRange(index: i, start: start, end: end))
            start = end + 1
        }
        return result
    }

    /// Ambil nama file dari header Content-Disposition bila ada.
    static func fileName(fromContentDisposition header: String?) -> String? {
        guard let header else { return nil }
        // filename*=UTF-8''nama%20file.zip  (RFC 5987)
        if let range = header.range(of: "filename*=", options: .caseInsensitive) {
            var value = String(header[range.upperBound...])
            if let semi = value.firstIndex(of: ";") { value = String(value[..<semi]) }
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if let tick = value.range(of: "''") {
                value = String(value[tick.upperBound...])
            }
            if let decoded = value.removingPercentEncoding, !decoded.isEmpty {
                return sanitize(decoded)
            }
        }
        if let range = header.range(of: "filename=", options: .caseInsensitive) {
            var value = String(header[range.upperBound...])
            if let semi = value.firstIndex(of: ";") { value = String(value[..<semi]) }
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if let decoded = value.removingPercentEncoding, !decoded.isEmpty {
                return sanitize(decoded)
            }
        }
        return nil
    }

    static func fileName(from url: URL) -> String {
        let last = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        if last.isEmpty || last == "/" { return "unduhan" }
        return sanitize(last)
    }

    static func sanitize(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "unduhan" : cleaned
    }

    /// Nama unik bila file tujuan sudah ada: "file (1).zip"
    static func uniqueFileName(_ name: String, existing: Set<String>) -> String {
        guard existing.contains(name) else { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var i = 1
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"
            if !existing.contains(candidate) { return candidate }
            i += 1
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB, .useBytes]
        return f.string(fromByteCount: max(0, bytes))
    }

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "0 KB/s" }
        return formatBytes(Int64(bytesPerSecond)) + "/s"
    }

    static func formatETA(remainingBytes: Int64, bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0, remainingBytes > 0 else { return "--:--" }
        let seconds = Int(Double(remainingBytes) / bytesPerSecond)
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    static let downloadableExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "pdf", "mp4", "mkv", "mov",
        "avi", "webm", "mp3", "m4a", "wav", "flac", "ogg", "apk", "ipa", "iso",
        "dmg", "exe", "msi", "docx", "xlsx", "pptx", "doc", "xls", "ppt", "epub",
        "mobi", "bin", "img", "deb", "rpm", "jar", "torrent"
    ]

    static func isDownloadableURL(_ url: URL) -> Bool {
        downloadableExtensions.contains(url.pathExtension.lowercased())
    }

    /// MIME yang jelas bukan halaman web biasa.
    static func isDownloadableMIME(_ mime: String?) -> Bool {
        guard let mime = mime?.lowercased() else { return false }
        if mime.hasPrefix("text/html") || mime.hasPrefix("text/plain") { return false }
        let prefixes = ["application/octet-stream", "application/zip", "application/pdf",
                        "application/x-", "video/", "audio/", "application/vnd.android"]
        return prefixes.contains { mime.hasPrefix($0) }
    }
}
