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
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let lightImpactGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let softImpactGenerator = UIImpactFeedbackGenerator(style: .soft)
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    static func selection() {
        selectionGenerator.selectionChanged()
    }

    static func impactLight() {
        lightImpactGenerator.impactOccurred()
    }

    static func impactSoft() {
        softImpactGenerator.impactOccurred()
    }

    static func success() {
        notificationGenerator.notificationOccurred(.success)
    }

    static func warning() {
        notificationGenerator.notificationOccurred(.warning)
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
