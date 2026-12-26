import SafariServices
import SwiftUI

/// Yayınında video olmayan bölümü YouTube'un kendi sayfasında arar; izleme uygulamanın içinde olur, dosya inmez.
struct YouTubeSearch: Identifiable {
    let id = UUID()
    let url: URL

    init?(show: String, episode: String) {
        var parts = URLComponents(string: "https://www.youtube.com/results")!
        parts.queryItems = [URLQueryItem(name: "search_query", value: "\(show) \(episode)")]
        // YouTube + işaretini boşluk sayar.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { return nil }
        self.url = url
    }
}

struct SafariPage: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let page = SFSafariViewController(url: url)
        page.dismissButtonStyle = .close
        return page
    }

    func updateUIViewController(_ page: SFSafariViewController, context: Context) {}
}
