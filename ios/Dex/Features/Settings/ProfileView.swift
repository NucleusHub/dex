import NucleusUI
import SwiftUI

/// The signed-in Nucleus ID: who you are, and the theme your apps start with.
struct ProfileView: View {
    @Environment(NucleusID.self) private var auth
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    /// An account theme picked but not saved yet, while asking whether the apps take it too.
    @State private var pendingAccent: NucleusAccent?
    @State private var flash: String?
    @State private var scanning = false
    /// Read once the scanner is gone, so a problem's alert isn't presented over it.
    @State private var scannedText: String?
    @State private var approving: QRLogin.Prompt?
    @State private var approvedDevice: String?
    @State private var notice: LocalizedStringResource?

    var body: some View {
        NucleusPage("Profile") {
            if let user = auth.user {
                VStack(spacing: 10) {
                    Text(verbatim: String((user.name.isEmpty ? user.handle : user.name).prefix(1)).uppercased())
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 84)
                        .background(Circle().fill(Nucleus.primaryGradient))
                    Text(verbatim: user.name)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Nucleus.primaryText)
                    Text(verbatim: "@\(user.handle)")
                        .font(.system(size: 15))
                        .foregroundStyle(Nucleus.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .nucleusGlass(cornerRadius: NucleusRadius.card)
                .padding(.bottom, 28)

                NucleusSection("Account theme", footer: Text(flash.map { LocalizedStringKey($0) } ?? "Apps you sign in to start with this theme. You can push it to the ones you already use too.")) {
                    NucleusAccentPicker("Theme", selection: Binding(
                        get: { pendingAccent ?? NucleusTheme.shared.account?.accent ?? .nucleus },
                        set: { pendingAccent = $0 }
                    ))
                    .confirmationDialog("Change the theme in your apps too?",
                                        isPresented: Binding(get: { pendingAccent != nil }, set: { if !$0 { pendingAccent = nil } }),
                                        titleVisibility: .visible, presenting: pendingAccent) { accent in
                        Button("Change in all apps") { save(accent, applyToApps: true) }
                        Button("Only new apps") { save(accent, applyToApps: false) }
                    } message: { _ in
                        Text("Apps you sign in to from now on start with this theme either way.")
                    }
                }

                NucleusSection(footer: Text("Scan the QR code on a Nucleus sign-in page, then approve it here.")) {
                    SwipeSafeButton { scanning = true } label: {
                        NucleusRow("Sign in on another device", icon: IconTile("qrcode", tint: .violet)) { Chevron() }
                    }
                    .buttonStyle(NucleusRowButtonStyle())
                }

                NucleusSection("Nucleus ID", footer: Text("Opens \(NucleusID.origin.host() ?? "") in your browser.")) {
                    if let email = user.email, !email.isEmpty {
                        NucleusRow("Email", icon: IconTile("envelope.fill", tint: .sky)) {
                            Text(verbatim: email).foregroundStyle(Nucleus.secondaryText).lineLimit(1)
                        }
                    }
                    link("Manage your account", icon: "person.crop.circle.fill", tint: .indigo, url: NucleusID.manageAccountURL())
                    link("Connected apps", icon: "app.connected.to.app.below.fill", tint: .teal, url: NucleusID.manageAccountURL(tab: "apps"))
                    SwipeSafeButton { openURL(NucleusID.deleteAccountURL) } label: {
                        NucleusRow("Delete Nucleus ID account", titleColor: Nucleus.danger) { Image(systemName: "arrow.up.right").foregroundStyle(Nucleus.secondaryText) }
                    }
                    .buttonStyle(NucleusRowButtonStyle())
                }
            }
        }
        // Signed out (or expired) while here: nothing left to show.
        .onChange(of: auth.isSignedIn) { _, signedIn in if !signedIn { dismiss() } }
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            if let text = scannedText { scannedText = nil; scanned(text) }
        }) {
            QRScannerSheet(caption: "Point the camera at the QR code on the sign-in page.") { scannedText = $0 }
        }
        .sheet(item: $approving, onDismiss: {
            if let device = approvedDevice { approvedDevice = nil; notice = "Signed in on \(device)." }
        }) { prompt in
            QRApproveSheet(prompt: prompt) { approvedDevice = prompt.device }
        }
        .alert(Text(notice ?? ""), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {}
    }

    /// A website's sign-in request on this account's server: bind it to this account, then ask.
    private func scanned(_ text: String) {
        Task {
            do {
                switch try? NucleusServer.scanned(text) {
                case .webLogin(let id, let server)?:
                    guard NucleusDiscovery.sameOrigin(server.origin, NucleusID.origin) else { throw QRLogin.Problem.otherServer }
                    approving = try await QRLogin.scan(id, on: NucleusID.origin, send: auth.authorized)
                case .appLogin?: throw QRLogin.Problem.alreadySignedIn
                default: throw QRLogin.Problem.notSignIn
                }
            } catch {
                Haptics.error()
                notice = (error as? QRLogin.Problem ?? .failed).message
            }
        }
    }

    private func link(_ title: LocalizedStringKey, icon: String, tint: NucleusTint, url: URL) -> some View {
        SwipeSafeButton { openURL(url) } label: {
            NucleusRow(title, icon: IconTile(icon, tint: tint)) {
                Image(systemName: "arrow.up.right").foregroundStyle(Nucleus.secondaryText)
            }
        }
        .buttonStyle(NucleusRowButtonStyle())
    }

    /// Saves the account theme; with `applyToApps` this app takes it straight away too.
    private func save(_ accent: NucleusAccent, applyToApps: Bool) {
        Task {
            do {
                try await auth.setAccountAccent(accent, applyToApps: applyToApps)
                if applyToApps { NucleusTheme.shared.app = accent }
                show(applyToApps ? String(localized: "Your apps switch to it the next time they open.")
                                 : String(localized: "Apps you sign in to from now on start with it."))
            } catch {
                Haptics.error()
                show(String(localized: "Couldn't save the theme to your account."))
            }
        }
    }

    private func show(_ message: String) {
        withAnimation { flash = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { withAnimation { flash = nil } }
    }
}
