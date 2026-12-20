import NucleusUI
import SwiftUI

struct WelcomeView: View {
    @Environment(Preferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    /// Opens the server sign-in once Welcome is gone.
    var onSignIn: () -> Void = {}

    var body: some View {
        NucleusWelcome(
            title: "Dex",
            subtitle: "Every Pokémon card ever released, and the ones you own.",
            points: [
                WelcomePoint("rectangle.stack.fill", tint: .indigo, title: "The whole catalog", message: "Browse every series and set, and see your progress fill in."),
                WelcomePoint("camera.viewfinder", tint: .pink, title: "Scan to add", message: "Point the camera at a card and Dex finds it, in English, Japanese, Korean and more."),
                WelcomePoint("wifi.slash", tint: .teal, title: "Works offline", message: "Your collection and the catalog live on this iPhone, even when the server is down."),
                WelcomePoint("arrow.triangle.2.circlepath", tint: .violet, title: "Syncs with Nucleus", message: "Sign in to your Nucleus server to keep your devices in step."),
            ],
            primary: "Connect to your server",
            onStart: {
                onSignIn()
                finish()
            },
            hero: {
                Image(systemName: "rectangle.portrait.on.rectangle.portrait.angled.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(.white)
                    .frame(width: 110, height: 110)
                    .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Nucleus.primaryGradient))
                    .shadow(color: Nucleus.accent.opacity(0.4), radius: 30)
            },
            footer: {
                Button("Not now", action: finish)
                    .buttonStyle(NucleusSecondaryButtonStyle())
            }
        )
        .background(NucleusBackground())
    }

    private func finish() {
        Haptics.tap()
        preferences.hasSeenWelcome = true
        dismiss()
    }
}
