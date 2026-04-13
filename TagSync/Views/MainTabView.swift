import SwiftUI

struct MainTabView: View {
    @ObservedObject private var player = PlayerController.shared
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            TrackListView()
                .tabItem { Label("Tracks", systemImage: "music.note.list") }
                .tag(0)

            ArtistListView()
                .tabItem { Label("Artists", systemImage: "person.2.fill") }
                .tag(1)

            GenreListView()
                .tabItem { Label("Genres", systemImage: "music.quarternote.3") }
                .tag(2)

            PlaylistsView()
                .tabItem { Label("Playlists", systemImage: "list.bullet.rectangle.portrait") }
                .tag(3)
        }
        // ✅ fullScreenCover lives here at the root — avoids "presentation in progress"
        // conflicts that occurred when it was inside MiniPlayerView inside a sheet.
        .fullScreenCover(isPresented: $player.showNowPlaying) {
            NowPlayingView()
        }
    }
}
