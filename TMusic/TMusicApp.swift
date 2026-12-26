import SwiftUI

@main
struct TMusicApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(Library.shared)
                .environment(Player.shared)
                .environment(Dialogs.shared)
                .environment(EpisodeDownloads.shared)
                .environment(Subtitles.shared)
                .environment(\.locale, Locale(identifier: "tr"))
        }
        // Uygulama kapalıyken biten indirmeleri kitaplığa ekle.
        .backgroundTask(.urlSession(EpisodeDownloads.sessionID)) { _ = await EpisodeDownloads.shared }
    }
}

enum AppTab: Hashable { case home, music, podcasts, playlists }

struct RootView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    @State private var tab = AppTab.home

    var body: some View {
        @Bindable var player = player
        TabView(selection: $tab) {
            NavigationStack { HomeView() }
                .miniPlayer()
                .tabItem { Label("Ana Sayfa", systemImage: "house.fill") }.tag(AppTab.home)
            NavigationStack { MusicView() }
                .miniPlayer()
                .tabItem { Label("Müzik", systemImage: "music.note") }.tag(AppTab.music)
            NavigationStack { PodcastsView() }
                .miniPlayer()
                .tabItem { Label("Podcast", systemImage: "play.rectangle.fill") }.tag(AppTab.podcasts)
            NavigationStack { PlaylistsView() }
                .miniPlayer()
                .tabItem { Label("Listeler", systemImage: "music.note.list") }.tag(AppTab.playlists)
        }
        .sidebarOnPad()
        .fullScreenCover(isPresented: $player.showPlayer) { NowPlayingView().modifier(DialogHost(active: true)) }
        .modifier(DialogHost(active: !player.showPlayer))
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .active { Task { await library.scan() } } else { player.savePosition() }
        }
        .onOpenURL { url in
            if Spotify.isReturn(url) { return }
            Task { await library.importFiles([url], as: tab == .podcasts ? .podcast : .music) }
        }
    }
}

extension View {
    func miniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
    }

    @ViewBuilder func sidebarOnPad() -> some View {
        if #available(iOS 18, *) { tabViewStyle(.sidebarAdaptable) } else { self }
    }
}
