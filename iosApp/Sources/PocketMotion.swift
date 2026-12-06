import SwiftUI
import UIKit

enum PocketMotion {
    static let snappy = Animation.spring(response: 0.30, dampingFraction: 0.84)
    static let tactile = Animation.spring(response: 0.24, dampingFraction: 0.76)
    static let gentle = Animation.spring(response: 0.42, dampingFraction: 0.88)
    static let reducedFade = Animation.easeInOut(duration: 0.15)

    static func animation(_ preferred: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reducedFade : preferred
    }

    static func withMotion(
        _ preferred: Animation = snappy,
        reduceMotion: Bool,
        _ body: () -> Void
    ) {
        withAnimation(animation(preferred, reduceMotion: reduceMotion), body)
    }
}

@MainActor
enum PocketHaptics {
    static func selection() {
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }

    static func impactLight() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }

    static func impactSoft() {
        let generator = UIImpactFeedbackGenerator(style: .soft)
        generator.impactOccurred()
    }

    static func success() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }

    static func warning() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
    }
}

struct PocketPressButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.975
    var pressedOpacity: Double = 0.92
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        configuration.label
            .scaleEffect(isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(isPressed ? pressedOpacity : 1.0)
            .animation(PocketMotion.animation(PocketMotion.tactile, reduceMotion: reduceMotion), value: isPressed)
    }
}
