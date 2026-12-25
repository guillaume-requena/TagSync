import AppIntents

// These intents are compiled into the app and the widget extension. Being audio playback
// intents, iOS runs them in the app's process (launching it in the background if needed,
// which takes the "audio" background mode in Info.plist), where the player lives; in the
// extension they only need to exist.

/// Plays a random track near a tempo, then the other tracks around that tempo, shuffled.
@available(iOS 17.0, *)
struct PlayRandomIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Lecture au hasard"
    static var description = IntentDescription("Lance un morceau au hasard autour d'un tempo.")
    /// From the Lock Screen too, without unlocking: it only starts music, like Music does.
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Tempo (BPM)", default: 130, inclusiveRange: (60, 200))
    var bpm: Int

    init() {}
    init(bpm: Int) { self.bpm = bpm }

    static var parameterSummary: some ParameterSummary {
        Summary("Lecture au hasard vers \(\.$bpm) BPM")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RandomPlay.playRandom(near: Double(bpm))
        #endif
        return .result()
    }
}

@available(iOS 17.0, *)
struct TogglePlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Lecture / pause"
    static var isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RandomPlay.togglePlayback()
        #endif
        return .result()
    }
}

/// The widget's − / + buttons. Only writes the shared tempo, so it can run in the widget
/// extension; the widget redraws once it's done.
@available(iOS 17.0, *)
struct AdjustTargetBPMIntent: AppIntent {
    static var title: LocalizedStringResource = "Changer le tempo du widget"
    static var isDiscoverable = false

    @Parameter(title: "Pas")
    var step: Int

    init() {}
    init(step: Int) { self.step = step }

    func perform() async throws -> some IntentResult {
        WidgetShared.targetBPM += step
        return .result()
    }
}
