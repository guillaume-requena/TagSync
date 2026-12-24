import AppIntents
import SwiftUI
import WidgetKit

@main
struct TagSyncWidgets: WidgetBundle {
    var body: some Widget {
        RandomWidget()
        ChallengeWidget()
        if #available(iOS 18.0, *) {
            RandomControl()
        }
    }
}

// MARK: – Control Center / Action button

@available(iOS 18.0, *)
struct RandomControlConfig: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "Au hasard"

    @Parameter(title: "Tempo (BPM)", default: 130, inclusiveRange: (60, 200))
    var bpm: Int
}

/// The same random pick as the widget, from Control Center, the Lock Screen or the Action button.
@available(iOS 18.0, *)
struct RandomControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "RandomPickControl", intent: RandomControlConfig.self) { config in
            ControlWidgetButton(action: PlayRandomIntent(bpm: config.bpm)) {
                Label("Au hasard · \(config.bpm) BPM", systemImage: "dice.fill")
            }
        }
        .displayName("Au hasard")
        .description("Lance un morceau au hasard autour d'un tempo.")
    }
}
