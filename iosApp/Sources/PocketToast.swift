import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class PocketToastCenter {
    struct ToastItem: Identifiable {
        let id = UUID()
        let message: String
        let icon: String
        let actionTitle: String?
        let duration: TimeInterval
        let onAction: (@MainActor () -> Void)?
    }

    private(set) var current: ToastItem?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    func showStatus(_ message: String, icon: String = "checkmark.circle.fill", duration: TimeInterval = 3.0) {
        present(ToastItem(message: message, icon: icon, actionTitle: nil, duration: duration, onAction: nil))
    }

    func showUndo(
        _ message: String,
        icon: String = "trash",
        actionTitle: String = "撤销",
        duration: TimeInterval = 5.0,
        undo: @escaping @MainActor () -> Void
    ) {
        present(ToastItem(message: message, icon: icon, actionTitle: actionTitle, duration: duration, onAction: undo))
    }

    func triggerAction() {
        guard let item = current, let action = item.onAction else { return }
        dismiss(id: item.id)
        action()
        showStatus("已撤销", icon: "arrow.uturn.backward.circle.fill", duration: 1.6)
    }

    func dismiss(id: UUID? = nil) {
        guard id == nil || current?.id == id else { return }
        dismissTask?.cancel()
        dismissTask = nil
        current = nil
    }

    private func present(_ item: ToastItem) {
        dismissTask?.cancel()
        current = item
        UIAccessibility.post(notification: .announcement, argument: item.message)
        let targetID = item.id
        let seconds = max(0.5, item.duration)
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.current?.id == targetID else { return }
            self.dismiss(id: targetID)
        }
    }
}

private struct PocketToastCenterKey: EnvironmentKey {
    @MainActor static let defaultValue = PocketToastCenter()
}

extension EnvironmentValues {
    var toastCenter: PocketToastCenter {
        get { self[PocketToastCenterKey.self] }
        set { self[PocketToastCenterKey.self] = newValue }
    }
}

private struct PocketToastView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    let item: PocketToastCenter.ToastItem
    let onAction: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let shape = PocketStyle.continuous(PocketStyle.Radius.medium)
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        HStack(spacing: PocketStyle.Space.xs) {
            Image(systemName: item.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.resolvedAccentColor)
                .frame(width: 24, height: 24)
                .background(
                    appearance.resolvedAccentColor.opacity(0.14),
                    in: PocketStyle.continuous(PocketStyle.Radius.nested)
                )
                .accessibilityHidden(true)

            Text(item.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            if let actionTitle = item.actionTitle {
                Button(actionTitle) {
                    PocketHaptics.selection()
                    onAction()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(appearance.resolvedAccentColor)
                .padding(.horizontal, PocketStyle.Space.xs)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.leading, PocketStyle.Space.xs)
        .padding(.trailing, PocketStyle.Space.xxs)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .modifier(PocketSurface(shape: shape, role: .control, fallback: .card, interactive: true, usesGlass: true))
        .shadow(
            color: .black.opacity(transparent ? (scheme == .dark ? 0.30 : 0.12) : (scheme == .dark ? 0.22 : 0.08)),
            radius: transparent ? 16 : 8,
            x: 0,
            y: transparent ? 6 : 3
        )
        .accessibilityElement(children: .contain)
        .gesture(
            DragGesture(minimumDistance: 8)
                .onEnded { value in
                    if value.translation.height < -16 {
                        onDismiss()
                    }
                }
        )
    }
}

struct PocketToastOverlayModifier: ViewModifier {
    @Environment(\.toastCenter) private var toastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            ZStack {
                if let toast = toastCenter.current {
                    PocketToastView(
                        item: toast,
                        onAction: { toastCenter.triggerAction() },
                        onDismiss: { toastCenter.dismiss(id: toast.id) }
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.96))
                    )
                    .id(toast.id)
                }
            }
            .padding(.top, PocketStyle.Space.xs)
            .padding(.horizontal, PocketStyle.Space.md)
            .frame(maxWidth: .infinity)
            .animation(PocketMotion.animation(PocketMotion.snappy, reduceMotion: reduceMotion), value: toastCenter.current?.id)
        }
    }
}

extension View {
    func pocketToastOverlay() -> some View {
        modifier(PocketToastOverlayModifier())
    }
}
