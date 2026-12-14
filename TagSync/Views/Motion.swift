import SwiftUI
import UIKit

/// How things move: springs (they pick up from wherever the view is, so a gesture can take
/// over at any time), the speed of a finger carried into the animation that follows it, and
/// where a flick would land.
enum Motion {
    /// Most moves: no overshoot.
    static let standard = Animation.spring(response: 0.35, dampingFraction: 1)
    /// After a flick: a touch of bounce, since the gesture carried momentum.
    static let flick = Animation.spring(response: 0.35, dampingFraction: 0.82)

    /// A spring that starts at the finger's speed (points per second), from `current` to
    /// `target`: no seam between the drag and what follows.
    static func handoff(velocity: CGFloat, from current: CGFloat, to target: CGFloat,
                        response: Double = 0.35, damping: Double = 1) -> Animation {
        let distance = target - current
        let relative = abs(distance) < 1 ? 0 : velocity / distance
        let stiffness = pow(2 * .pi / response, 2)
        return .interpolatingSpring(mass: 1, stiffness: stiffness,
                                    damping: 4 * .pi * damping / response,
                                    initialVelocity: relative)
    }

    /// The finger's speed at release. `predictedEndTranslation` is where UIKit's scroll
    /// deceleration (0.998) would stop, about half a second of travel ahead.
    static func velocity(_ v: DragGesture.Value) -> CGSize {
        CGSize(width: (v.predictedEndTranslation.width - v.translation.width) * 2,
               height: (v.predictedEndTranslation.height - v.translation.height) * 2)
    }

    /// Past an edge, resistance grows the further you pull instead of a hard stop.
    static func rubberBand(_ overshoot: CGFloat, dimension: CGFloat, constant: CGFloat = 0.55) -> CGFloat {
        guard overshoot != 0, dimension > 0 else { return 0 }
        let sign: CGFloat = overshoot < 0 ? -1 : 1
        let x = abs(overshoot)
        return sign * (x * dimension * constant) / (dimension + constant * x)
    }
}

/// Haptics, kept for moments that mean something: a choice made, an action committed, an
/// outcome. Not on every touch.
enum Haptics {
    /// A tag or a playlist ticked on or off, a star rating.
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    /// A gesture committed (track skipped by a swipe).
    static func commit() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

/// A button that answers on touch-down: shrinks a little and dims, then springs back.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.94
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.08) : Motion.standard,
                       value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}
