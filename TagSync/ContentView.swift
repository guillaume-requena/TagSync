import SwiftUI

struct ContentView: View {
    var body: some View {
        MainTabView()
            .onOpenURL { url in
                // A tap on a widget's track: show what's playing.
                if url == WidgetShared.nowPlayingURL, PlayerController.shared.isActive {
                    PlayerController.shared.showNowPlaying = true
                }
            }
    }
}
