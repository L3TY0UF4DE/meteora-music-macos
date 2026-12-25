import SwiftUI

/// One-time Christmas thank-you shown after the splash on the first launch
/// following the holiday update.
struct MacHolidayGreetingView: View {
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.60)
                .ignoresSafeArea()

            VStack(spacing: 17) {
                Image(systemName: "snowflake")
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(Theme.accentBright)
                    .frame(width: 58, height: 58)
                    .background(Theme.accentGradient.opacity(0.28), in: Circle())
                    .overlay {
                        Circle().strokeBorder(.white.opacity(0.17), lineWidth: 0.8)
                    }
                    .accessibilityHidden(true)

                Text("Merry Christmas\nand Happy New Year!")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                Text("Thank you so much for trying out my project — it means the world to me! I wish you all good health and a wonderful 2027. See you in the new year!")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.80))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)

                Text("— L3TY0UF4DE, aka Thomas Wiebe")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accentBright)
                    .multilineTextAlignment(.center)

                Button {
                    onDismiss()
                } label: {
                    Text("Continue")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MacAccentButtonStyle())
                .padding(.top, 4)
            }
            .padding(.horizontal, 27)
            .padding(.vertical, 25)
            .frame(maxWidth: 390)
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.20, green: 0.12, blue: 0.36),
                        Color(red: 0.09, green: 0.055, blue: 0.16)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 28, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(.white.opacity(0.15), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Merry Christmas and Happy New Year! Thank you so much for trying out my project — it means the world to me! I wish you all good health and a wonderful 2027. See you in the new year! — L3TY0UF4DE, aka Thomas Wiebe")
    }
}
