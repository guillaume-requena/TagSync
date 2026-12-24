import SwiftUI

struct ContentView: View {
    @ObservedObject private var challenge = ChallengeStore.shared

    var body: some View {
        MainTabView()
            // Défi: full screen, from the flame in Tracks or the widget.
            .fullScreenCover(isPresented: $challenge.isPresented) { ChallengeView() }
            .onOpenURL { url in
                // A tap on a widget's track: show what's playing.
                if url == WidgetShared.nowPlayingURL, PlayerController.shared.isActive {
                    PlayerController.shared.showNowPlaying = true
                }
                // A tap on the Défi widget. Now Playing, if open, closes first: one full-screen
                // cover at a time.
                if url == ChallengeShared.url {
                    let player = PlayerController.shared
                    if player.showNowPlaying {
                        player.showNowPlaying = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { challenge.isPresented = true }
                    } else {
                        challenge.isPresented = true
                    }
                }
            }
    }
}
