import Foundation
import Observation
import UIKit

/// Bölümleri arka planda indirir; uygulama kapansa da indirme sürer.
@MainActor @Observable
final class EpisodeDownloads: NSObject {
    static let shared = EpisodeDownloads()
    nonisolated static let sessionID = "com.talhagks.tmusic.episodes"

    private struct Job: Codable {
        var episode: Episode
        var show: Show
    }

    /// Bölüm kimliği -> 0...1
    private(set) var progress: [String: Double] = [:]
    @ObservationIgnored private var session: URLSession!
    /// Arka plan servisi çalışmazsa kullanılan, uygulama açıkken süren indirme.
    @ObservationIgnored private var direct: URLSession!

    private override init() {
        super.init()
        let settings = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        settings.sessionSendsLaunchEvents = true
        session = URLSession(configuration: settings, delegate: self, delegateQueue: .main)
        direct = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        session.getAllTasks { tasks in
            let names = tasks.filter { $0.state == .running }.compactMap(\.taskDescription)
            Task { @MainActor in
                for name in names {
                    if let job = Self.job(name), self.progress[job.episode.id] == nil { self.progress[job.episode.id] = 0 }
                }
            }
        }
    }

    func start(_ episode: Episode, of show: Show) {
        guard progress[episode.id] == nil, let url = URL(string: PodcastService.secure(episode.url)),
              let data = try? JSONEncoder().encode(Job(episode: episode, show: show)) else { return }
        progress[episode.id] = 0
        run(url, String(decoding: data, as: UTF8.self), in: session)
    }

    private func run(_ url: URL, _ description: String, in session: URLSession) {
        let task = session.downloadTask(with: url)
        task.taskDescription = description
        task.resume()
    }

    func cancel(_ id: String) {
        progress[id] = nil
        for session in [session!, direct!] {
            session.getAllTasks { tasks in
                for task in tasks where Self.job(task.taskDescription)?.episode.id == id { task.cancel() }
            }
        }
    }

    nonisolated private static func job(_ text: String?) -> Job? {
        text.flatMap { try? JSONDecoder().decode(Job.self, from: Data($0.utf8)) }
    }

    private func add(_ file: URL, _ job: Job) async {
        defer {
            progress[job.episode.id] = nil
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
        let library = Library.shared
        guard let id = await library.importFiles([file], as: .podcast).first else { return }
        library.update(id) {
            $0.title = job.episode.title
            $0.artist = job.show.title
            $0.album = ""
            $0.kind = .podcast
            $0.episode = job.episode.id
        }
        Task { await Subtitles.shared.prepare(id, episode: job.episode) }
        guard library.item(id)?.isVideo == false else { return }
        let address = job.episode.art.isEmpty ? job.show.art : job.episode.art
        if let url = URL(string: PodcastService.secure(address)),
           let (data, _) = try? await URLSession.shared.data(from: url), let image = UIImage(data: data) {
            await library.setArt(image, for: [id])
        }
    }
}

extension EpisodeDownloads: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0, let id = Self.job(downloadTask.taskDescription)?.episode.id else { return }
        let share = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        MainActor.assumeIsolated {
            if let old = progress[id], share - old > 0.01 || share >= 1 { progress[id] = share }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let job = Self.job(downloadTask.taskDescription) else { return }
        let response = downloadTask.response as? HTTPURLResponse
        let good = (200..<300).contains(response?.statusCode ?? 200) && response?.mimeType?.hasPrefix("text/") != true
        // Geçici dosya bu işlev dönünce silinir, hemen taşınmalı.
        let folder = Library.support.appending(path: "Downloads/\(UUID().uuidString)")
        var name = job.episode.title.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>\n")).joined(separator: "-")
        name = String(name.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let file = folder.appending(path: "\(name.isEmpty ? "Bölüm" : name).\(job.episode.fileExtension)")
        var moved = false
        if good {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: location, to: file)
                moved = true
            } catch {}
        }
        MainActor.assumeIsolated {
            if moved {
                Task { await add(file, job) }
            } else {
                progress[job.episode.id] = nil
                Library.shared.message = "“\(job.episode.title)” indirilemedi. Sunucu dosyayı vermedi ya da cihazda yer kalmadı."
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var next = request
        next.url = request.url.flatMap { URL(string: PodcastService.secure($0.absoluteString)) }
        completionHandler(next)
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let description = task.taskDescription, let job = Self.job(description) else { return }
        let code = (error as? URLError)?.code
        let inBackground = session.configuration.identifier != nil
        let url = task.originalRequest?.url
        MainActor.assumeIsolated {
            if inBackground, let url, progress[job.episode.id] != nil,
               code != .cancelled, code != .notConnectedToInternet, code != .networkConnectionLost {
                run(url, description, in: direct)
                return
            }
            progress[job.episode.id] = nil
            if code != .cancelled {
                Library.shared.message = "“\(job.episode.title)” indirilemedi: \(error.localizedDescription)"
            }
        }
    }
}
