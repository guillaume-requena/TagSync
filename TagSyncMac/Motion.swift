import AppKit
import SwiftUI

/// How things move on the Mac: springs that start from wherever the view is (so they can be
/// interrupted), no bounce unless a gesture carried momentum.
enum Motion {
    /// Most moves: no overshoot.
    static let standard = Animation.spring(response: 0.35, dampingFraction: 1)

    /// `standard`, or a short cross-fade when Reduce Motion is on.
    static func standard(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : standard
    }
}

/// Trackpad feedback (Force Touch trackpads only), kept for a choice made: a tag ticked, an
/// energy set. Nothing on a mouse, nothing on every hover.
enum Haptics {
    static func selection() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

/// A button that answers on click-down: shrinks a little and dims, then springs back.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.08) : Motion.standard,
                       value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}
