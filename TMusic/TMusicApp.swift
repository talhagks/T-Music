import SwiftUI

@main
struct TMusicApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(Library.shared)
                .environment(Player.shared)
                .environment(\.locale, Locale(identifier: "tr"))
        }
    }
}

struct RootView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    @State private var tab = 0

    var body: some View {
        @Bindable var player = player
        TabView(selection: $tab) {
            NavigationStack { LibraryView(kind: .music) }
                .miniPlayer()
                .tabItem { Label("Müzik", systemImage: "music.note") }.tag(0)
            NavigationStack { LibraryView(kind: .podcast) }
                .miniPlayer()
                .tabItem { Label("Podcast", systemImage: "play.rectangle.fill") }.tag(1)
            NavigationStack { PlaylistsView() }
                .miniPlayer()
                .tabItem { Label("Listeler", systemImage: "music.note.list") }.tag(2)
        }
        .fullScreenCover(isPresented: $player.showPlayer) { NowPlayingView().messageAlert() }
        .modifier(MessageAlert(active: !player.showPlayer))
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .active { Task { await library.scan() } } else { player.savePosition() }
        }
        .onOpenURL { url in
            Task { await library.importFiles([url], as: tab == 1 ? .podcast : .music) }
        }
    }
}

struct MessageAlert: ViewModifier {
    @Environment(Library.self) private var library
    var active = true
    func body(content: Content) -> some View {
        content.alert("T-Music", isPresented: Binding(
            get: { active && library.message != nil },
            set: { if !$0 { library.message = nil } }
        )) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(library.message ?? "")
        }
    }
}

extension View {
    func messageAlert() -> some View { modifier(MessageAlert()) }
    func miniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
    }
}
