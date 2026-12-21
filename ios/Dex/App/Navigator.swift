import Foundation
import Observation

enum Route: Hashable {
    case series(String)
    case set(String)
    case binder(String)
    case search
    case settings
    case profile
    case catalog
}

/// A card opened from a list, with the list it came from so the detail can swipe through it.
struct CardRequest: Identifiable, Hashable {
    let cardId: String
    var siblings: [String] = []
    var id: String { cardId }
}

/// A sheet over everything else. One at a time, as iOS presents them.
enum Sheet: Identifiable, Hashable {
    case card(CardRequest)
    case newBinder
    case editBinder(String)
    case pickCard(binderID: String, position: Int)
    case signIn(NucleusServer?, NucleusID.Mode = .keep)
    /// A card no catalog has, entered by hand; `query` prefills it, `cardId` edits one.
    case handAdded(query: String = "", cardId: String? = nil)

    var id: Self { self }
}

/// A short message at the bottom.
struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let icon: String
}

/// The bottom bar's places; the scanner sits between them and opens over everything.
enum Tab: String, CaseIterable, Hashable {
    case dex, collection, binders, stats
}

/// Where the app is: the tab, pushed pages, the open sheet and the toast.
@MainActor
@Observable
final class Navigator {
    var tab: Tab = .dex
    var path: [Route] = []
    var sheet: Sheet?
    var scanning = false
    private(set) var toast: Toast?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    func open(_ route: Route) { path.append(route) }
    func present(_ sheet: Sheet) { self.sheet = sheet }

    func show(_ message: String, icon: String = "checkmark.circle.fill") {
        toast = Toast(message: message, icon: icon)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// `com.nucleushome.dex://card/<id>`, `…://set/<id>` and `…://binder/<id>`; nil for anything else, the OAuth redirect too.
    nonisolated static func link(_ url: URL) -> (kind: String, id: String)? {
        guard url.scheme == NucleusID.callbackScheme, let host = url.host(), ["card", "set", "binder"].contains(host) else { return nil }
        let id = url.lastPathComponent
        guard !id.isEmpty, id != "/" else { return nil }
        return (host, id)
    }
}
