import Foundation

enum MediaKind: String, Codable, CaseIterable, Identifiable {
    case music, podcast
    var id: String { rawValue }
    var title: String { self == .music ? "Müzik" : "Podcast" }
}

struct MediaItem: Identifiable, Codable, Hashable {
    var id = UUID()
    /// Belgeler klasörüne göre göreli yol.
    var file: String
    var title: String
    var artist = ""
    var album = ""
    var duration: Double = 0
    var isVideo = false
    var kind: MediaKind = .music
    var favorite = false
    var added = Date()
    var position: Double = 0
    var finished = false
    var lastPlayed: Date?
    /// İnternetten indirilen podcast bölümünün kimliği.
    var episode: String?
    /// Apple Music ya da Spotify parçası ve oradaki kimliği. Bu parçaların dosyası yoktur.
    var service: StreamService?
    var remoteID: String?
    /// İnmeden, internetten izlenen podcast videosunun adresi.
    var stream: String?
    /// Yalnızca çalma listesinde görünür; Müzik, Albümler ve Sanatçılar'da çıkmaz.
    var listOnly: Bool?

    var progress: Double { duration > 0 ? min(1, position / duration) : 0 }
    var inProgress: Bool { kind == .podcast && !finished && position > 5 }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var items: [UUID] = []
}

/// Albüm ya da sanatçı.
struct MediaGroup: Identifiable, Hashable {
    var id: String
    var title: String
    var subtitle: String
    var items: [MediaItem]
    var isArtist: Bool { id.hasPrefix("artist:") }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case newest, title, artist
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: "Son eklenen"
        case .title: "Ada göre"
        case .artist: "Sanatçıya göre"
        }
    }
}

func timeText(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds)
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
        : String(format: "%d:%02d", s / 60, s % 60)
}
