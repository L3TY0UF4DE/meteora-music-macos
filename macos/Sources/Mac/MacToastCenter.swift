import SwiftUI

/// App-wide, transient confirmation for queue actions on macOS. Deliberately
/// lightweight: one pill at the top, auto-dismissed, with a combined
/// accessibility label for VoiceOver.
@MainActor
final class ToastCenter: ObservableObject {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let symbol: String
    }

    @Published private(set) var current: Toast?
    private var dismissTask: Task<Void, Never>?

    func show(_ message: String, symbol: String = "checkmark.circle.fill") {
        guard !message.isEmpty else { return }
        dismissTask?.cancel()
        let toast = Toast(message: message, symbol: symbol)
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            current = toast
        }
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_900_000_000)
            guard !Task.isCancelled, let self, self.current?.id == toast.id else { return }
            withAnimation(.easeInOut(duration: 0.24)) {
                self.current = nil
            }
        }
    }
}

struct ToastHost: View {
    @EnvironmentObject private var center: ToastCenter

    var body: some View {
        VStack {
            if let toast = center.current {
                HStack(spacing: 9) {
                    Image(systemName: toast.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(red: 0.60, green: 0.96, blue: 0.77))
                    Text(toast.message)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 12)
                .background(
                    Color(red: 0.13, green: 0.10, blue: 0.21).opacity(0.96),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
                }
                .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(toast.message)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}
