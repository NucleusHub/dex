import Foundation
import NucleusUI
import Observation

enum CardDensity: String, CaseIterable, Codable {
    case comfortable, dense

    var columns: Int { self == .comfortable ? 3 : 4 }
}

/// How often prices are fetched. On every open is the default; the intervals also run in the background.
enum PriceRefresh: String, CaseIterable, Identifiable {
    case onOpen, hourly, sixHours, twelveHours, daily
    var id: String { rawValue }

    var interval: TimeInterval? {
        switch self {
        case .onOpen: nil
        case .hourly: 3600
        case .sixHours: 6 * 3600
        case .twelveHours: 12 * 3600
        case .daily: 24 * 3600
        }
    }

    var title: String {
        switch self {
        case .onOpen: String(localized: "Every time Dex opens")
        case .hourly: String(localized: "Every hour")
        case .sixHours: String(localized: "Every 6 hours")
        case .twelveHours: String(localized: "Every 12 hours")
        case .daily: String(localized: "Once a day")
        }
    }
}

/// Device-local preferences (UserDefaults). None of these sync; Dex's own settings live in `DexSettings`.
@MainActor
@Observable
final class Preferences {
    private let defaults: UserDefaults

    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var density: CardDensity { didSet { defaults.set(density.rawValue, forKey: "density") } }
    var hideCompleteSets: Bool { didSet { defaults.set(hideCompleteSets, forKey: "hideCompleteSets") } }
    var hasSeenWelcome: Bool { didSet { defaults.set(hasSeenWelcome, forKey: "hasSeenWelcome") } }
    /// Catalog languages beyond English, from TCGdex.
    var catalogLanguages: [CatalogLanguage] { didSet { defaults.set(catalogLanguages.map(\.rawValue), forKey: "catalogLanguages") } }
    /// The language the Dex tab shows series in.
    var browseLanguage: String { didSet { defaults.set(browseLanguage, forKey: "browseLanguage") } }
    var priceRefresh: PriceRefresh { didSet { defaults.set(priceRefresh.rawValue, forKey: "priceRefresh") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "appearance": AppearanceMode.dark.rawValue,
            "density": CardDensity.comfortable.rawValue,
            "hideCompleteSets": false,
            "hasSeenWelcome": false,
        ])
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .dark
        density = CardDensity(rawValue: defaults.string(forKey: "density") ?? "") ?? .comfortable
        hideCompleteSets = defaults.bool(forKey: "hideCompleteSets")
        hasSeenWelcome = defaults.bool(forKey: "hasSeenWelcome")
        catalogLanguages = (defaults.stringArray(forKey: "catalogLanguages") ?? []).compactMap(CatalogLanguage.init(rawValue:))
        browseLanguage = defaults.string(forKey: "browseLanguage") ?? "en"
        priceRefresh = PriceRefresh(rawValue: defaults.string(forKey: "priceRefresh") ?? "") ?? .onOpen
    }
}
