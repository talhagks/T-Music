import AVKit
import SwiftUI

struct MiniPlayer: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    var body: some View {
        if let item = player.current {
            HStack(spacing: 4) {
                Button { player.showPlayer = true } label: {
                    HStack(spacing: 12) {
                        Artwork(item: item, radius: 7).frame(width: item.isVideo ? 72 : 44, height: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.subheadline.weight(.semibold))
                            if !item.artist.isEmpty { Text(item.artist).font(.caption).opacity(0.85) }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Oynatıcıyı açar")
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.isPlaying ? "Duraklat" : "Oynat")
                Button { item.kind == .podcast ? player.skip(30) : player.next() } label: {
                    Image(systemName: item.kind == .podcast ? "goforward.30" : "forward.fill").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel(item.kind == .podcast ? "30 saniye ileri" : "Sonraki")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(8)
            .background(library.tint(item))
            .overlay(alignment: .bottom) { MiniProgress().padding(.horizontal, 10) }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .frame(maxWidth: 700)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }
}

private struct MiniProgress: View {
    @Environment(Player.self) private var player
    var body: some View {
        let share = player.duration > 0 ? min(1, player.time / player.duration) : 0
        GeometryReader { geo in
            Capsule().fill(.white.opacity(0.25))
            Capsule().fill(.white).frame(width: geo.size.width * share)
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

struct NowPlayingView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var showQueue = false
    @AppStorage("subtitles") private var showSubtitles = false
    @AppStorage("lyrics") private var showLyrics = false

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            if let item = player.current {
                VStack(spacing: 0) {
                    topBar(item)
                    if wide {
                        HStack(spacing: 32) {
                            stage(item).frame(maxWidth: .infinity, maxHeight: .infinity)
                            controls(item).frame(width: min(400, geo.size.width * 0.42))
                        }
                        .padding(.horizontal, 24)
                    } else {
                        stage(item).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, item.isVideo ? 0 : 28)
                        controls(item).frame(maxWidth: 600).padding(.horizontal, 24)
                    }
                }
                .padding(.bottom, 12)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .background { backdrop }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .tint(.white)
        .sheet(isPresented: $showQueue) { QueueView() }
    }

    @ViewBuilder private var backdrop: some View {
        if let item = player.current {
            ZStack {
                library.tint(item)
                LinearGradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.5), value: item.id)
        }
    }

    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { if $0.translation.height > 80 { player.showPlayer = false } }
    }

    private func topBar(_ item: MediaItem) -> some View {
        HStack {
            Button { player.showPlayer = false } label: { icon("chevron.down") }.accessibilityLabel("Kapat")
            Spacer()
            Text(item.album.isEmpty ? "Şimdi çalıyor" : item.album).font(.subheadline.weight(.semibold)).lineLimit(1)
            Spacer()
            if item.kind == .podcast {
                Button { showSubtitles.toggle() } label: { icon(showSubtitles ? "captions.bubble.fill" : "captions.bubble") }
                    .accessibilityLabel(showSubtitles ? "Altyazıyı kapat" : "Altyazıyı aç")
            } else if !item.isVideo {
                Button { showLyrics.toggle() } label: { icon(showLyrics ? "quote.bubble.fill" : "quote.bubble") }
                    .accessibilityLabel(showLyrics ? "Sözleri kapat" : "Sözleri göster")
                Button {
                    // Sözler açıkken bu düğme görünür bir şey yapsın.
                    if showLyrics { showLyrics = false } else { player.vinyl.toggle() }
                } label: { icon(player.vinyl ? "photo" : "opticaldisc") }
                    .accessibilityLabel(player.vinyl ? "Kapağı göster" : "Pikabı göster")
            }
            RoutePicker().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
        }
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .gesture(pullDown)
    }

    @ViewBuilder private func stage(_ item: MediaItem) -> some View {
        if item.isVideo {
            VStack(spacing: 16) {
                VideoView(player: player.av).aspectRatio(16 / 9, contentMode: .fit)
                    .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                if showSubtitles { SubtitleLine(item: item).frame(maxHeight: 130) }
            }
        } else if item.kind == .podcast ? showSubtitles : showLyrics {
            SubtitleList(item: item).id(item.id).frame(maxWidth: 700).padding(.bottom, 16)
        } else if player.vinyl {
            Turntable(item: item)
                .frame(maxWidth: 620, maxHeight: 620)
                .shadow(color: .black.opacity(0.35), radius: 28, y: 16)
                .padding(.vertical, 12)
                .gesture(pullDown)
        } else {
            Artwork(item: item, radius: 18).aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 560, maxHeight: 560)
                .shadow(color: .black.opacity(0.35), radius: 28, y: 16)
                .scaleEffect(player.isPlaying ? 1 : 0.84)
                .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
                .padding(.vertical, 12)
                .gesture(pullDown)
        }
    }

    private func controls(_ item: MediaItem) -> some View {
        let podcast = item.kind == .podcast
        return VStack(spacing: 18) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.title2.bold()).lineLimit(2)
                    if !item.artist.isEmpty { Text(item.artist).font(.title3).opacity(0.8).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { library.update(item.id) { $0.favorite.toggle() } } label: {
                    icon(item.favorite ? "heart.fill" : "heart").font(.title3)
                }
                .accessibilityLabel(item.favorite ? "Favorilerden çıkar" : "Favorilere ekle")
                Menu { ItemActions(item: item) } label: { icon("ellipsis").font(.title3) }.accessibilityLabel("Seçenekler")
            }
            Scrubber()
            HStack {
                Button { player.previous() } label: { icon("backward.fill") }.accessibilityLabel("Önceki")
                Spacer()
                if podcast {
                    Button { player.skip(-15) } label: { icon("gobackward.15") }.accessibilityLabel("15 saniye geri")
                    Spacer()
                }
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.black)
                        .frame(width: 74, height: 74)
                        .background(.white, in: Circle())
                }
                .accessibilityLabel(player.isPlaying ? "Duraklat" : "Oynat")
                Spacer()
                if podcast {
                    Button { player.skip(30) } label: { icon("goforward.30") }.accessibilityLabel("30 saniye ileri")
                    Spacer()
                }
                Button { player.next() } label: { icon("forward.fill") }.accessibilityLabel("Sonraki")
            }
            .font(.title)
            HStack {
                if podcast {
                    Menu {
                        Picker("Hız", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                            ForEach([0.75, 1, 1.25, 1.5, 1.75, 2] as [Float], id: \.self) { Text(speedText($0)).tag($0) }
                        }
                    } label: {
                        Text(speedText(player.speed)).fontWeight(.semibold).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Hız, \(speedText(player.speed))")
                } else {
                    Button { player.setShuffle(!player.shuffle) } label: { icon("shuffle").opacity(player.shuffle ? 1 : 0.55) }
                        .accessibilityLabel("Karışık").accessibilityAddTraits(player.shuffle ? .isSelected : [])
                }
                Spacer()
                Button { player.cycleRepeat() } label: {
                    icon(player.repeatMode == .one ? "repeat.1" : "repeat").opacity(player.repeatMode == .off ? 0.55 : 1)
                }
                .accessibilityLabel("Tekrar")
                .accessibilityValue(["Kapalı", "Tümü", "Tek parça"][player.repeatMode.rawValue])
                Spacer()
                // Bu parçaları başka uygulama çaldığı için uygulama arka plandayken zamanlayıcı işlemez.
                if item.service == nil {
                    sleepMenu
                    Spacer()
                }
                Button { showQueue = true } label: { icon("list.bullet") }.accessibilityLabel("Sıradakiler")
            }
        }
        .buttonStyle(.plain)
    }

    private var sleepMenu: some View {
        Menu {
            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) dakika") { player.sleep = .at(Date().addingTimeInterval(Double(minutes) * 60)) }
            }
            Button("Bu bitince") { player.sleep = .endOfItem }
            if player.sleep != .off { Button("Zamanlayıcıyı kapat", role: .destructive) { player.sleep = .off } }
        } label: {
            HStack(spacing: 2) {
                icon(player.sleep == .off ? "moon.zzz" : "moon.zzz.fill")
                if case .at(let date) = player.sleep {
                    Text(date, style: .time).font(.footnote).monospacedDigit()
                }
            }
            .opacity(player.sleep == .off ? 0.7 : 1)
        }
        .accessibilityLabel("Uyku zamanlayıcısı")
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).imageScale(.large).frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func speedText(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "tr"))) + "×"
    }
}

/// Saat her yarım saniyede değişir; yalnızca bu görünüm yeniden çizilsin.
private struct Scrubber: View {
    @Environment(Player.self) private var player
    @State private var dragged: Double?

    var body: some View {
        let shown = dragged ?? player.time
        VStack(spacing: 2) {
            Slider(value: Binding(get: { min(shown, max(player.duration, 1)) }, set: { dragged = $0 }), in: 0...max(player.duration, 1)) { editing in
                if !editing, let target = dragged {
                    player.seek(to: target)
                    dragged = nil
                }
            }
            .accessibilityLabel("Konum")
            .accessibilityValue(timeText(shown))
            HStack {
                Text(timeText(shown))
                Spacer()
                Text("-" + timeText(player.duration - shown))
            }
            .font(.footnote).monospacedDigit().opacity(0.85)
        }
    }
}

private struct QueueView: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(player.upNext) { item in
                Button { player.jump(to: item.id) } label: {
                    HStack(spacing: 12) {
                        Artwork(item: item, radius: 6).frame(width: 44, height: 44)
                        VStack(alignment: .leading) {
                            Text(item.title)
                            if !item.artist.isEmpty { Text(item.artist).font(.subheadline).foregroundStyle(.secondary) }
                        }
                        .lineLimit(1)
                    }
                }
                .foregroundStyle(.primary)
            }
            .listStyle(.plain)
            .overlay { if player.upNext.isEmpty { ContentUnavailableView("Sırada bir şey yok", systemImage: "list.bullet") } }
            .navigationTitle("Sıradakiler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Bitti") { dismiss() } }
        }
        .tint(Color.accentColor)
        .presentationDetents([.medium, .large])
    }
}

/// Tam ekran, resim içinde resim ve altyazı sistem oynatıcısından gelir.
private struct VideoView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.updatesNowPlayingInfoCenter = false
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
