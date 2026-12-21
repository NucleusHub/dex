import Foundation

enum Condition: String, Codable, CaseIterable, Identifiable {
    case mint, near_mint, excellent, good, played, poor

    var id: String { rawValue }

    var short: String {
        switch self {
        case .mint: "M"
        case .near_mint: "NM"
        case .excellent: "EX"
        case .good: "GD"
        case .played: "PL"
        case .poor: "PO"
        }
    }

    var title: String {
        switch self {
        case .mint: String(localized: "Mint")
        case .near_mint: String(localized: "Near mint")
        case .excellent: String(localized: "Excellent")
        case .good: String(localized: "Good")
        case .played: String(localized: "Played")
        case .poor: String(localized: "Poor")
        }
    }
}

enum PriceSource: String, Codable, CaseIterable, Identifiable {
    case cardmarket, tcgplayer
    var id: String { rawValue }
}

enum BinderLayout: String, Codable, CaseIterable, Identifiable {
    case twoByTwo = "2x2", threeByThree = "3x3"

    var id: String { rawValue }
    var columns: Int { self == .twoByTwo ? 2 : 3 }
    var perPage: Int { columns * columns }
}

struct Purchase: Codable, Equatable {
    var price: Double?
    var currency: String = "EUR"
    var date: String?
    var source: String = ""
}

/// One card you own. "Not owned" is the absence of a row, keyed on the catalog's stable card id.
struct CollectionItem: Codable, Equatable, Identifiable {
    var cardId: String
    var setId: String
    var seriesId: String
    var quantity: Int = 1
    var condition: Condition = .near_mint
    var language: String = "en"
    var notes: String = ""
    var favorite: Bool = false
    var purchase: Purchase?
    var addedAt: String
    var updatedAt: String
    /// Your own picture of the card (`local:` until synced, then the server's upload path); optional so older saves load.
    var photo: String?

    var id: String { cardId }
}

struct BinderCover: Codable, Equatable {
    enum Kind: String, Codable { case none, upload, set, card }
    var kind: Kind = .none
    var url: String = ""
    var refId: String = ""
}

struct BinderSlot: Codable, Hashable {
    var position: Int
    var cardId: String
}

/// A book of fixed-grid pages. Slots are sparse absolute positions, so changing the layout re-flows the same list.
struct Binder: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var layout: BinderLayout = .threeByThree
    var pageCount: Int = 1
    var cover = BinderCover()
    var slots: [BinderSlot] = []
    /// What the server says this account may do; a binder made here is the owner's.
    var role: String = "owner"
    var canEditCards = true
    var canEditBinder = true
    var shared = false
    var createdAt: String
    var updatedAt: String

    /// At least as many pages as the furthest card needs.
    var pages: Int { max(pageCount, (slots.map(\.position).max() ?? -1) / layout.perPage + 1) }
    var isOwner: Bool { role == "owner" }

    func card(at position: Int) -> String? { slots.first { $0.position == position }?.cardId }
}

struct DexSettings: Codable, Equatable {
    var preferredPriceSource: PriceSource = .cardmarket
    var defaultBinderLayout: BinderLayout = .threeByThree
    var showUnowned = true
    var showPricesInGrid = false
}

/// Everything personal, kept on the device. `pending` lists what changed here since the server last took it,
/// and `deleted` the records removed here that the server still has to drop.
/// Cards added by hand: device-only, priceless, and handed over to the catalog card once it arrives.
enum HandAdded {
    static let prefix = "custom:"
    static let setId = "custom"
    static func contains(_ cardId: String) -> Bool { cardId.hasPrefix(prefix) }
}

struct DexDocument: Codable, Equatable {
    var items: [String: CollectionItem] = [:]
    var binders: [Binder] = []
    var settings = DexSettings()
    var pending: Set<String> = []
    var deleted: [String: String] = [:]
    /// Cards no catalog has yet, added by hand; optional so older saves load.
    var customCards: [String: Card]?

    var isEmpty: Bool { items.isEmpty && binders.isEmpty }

    enum Key {
        static let settings = "settings"
        static func item(_ cardId: String) -> String { "item:\(cardId)" }
        static func binder(_ id: String) -> String { "binder:\(id)" }
    }
}
