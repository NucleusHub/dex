import Foundation

/// The global catalog, as the server's `shapeSeries` / `shapeSet` / `shapeCard` write it. Read-only on the device.
struct Series: Codable, Hashable, Identifiable {
    var seriesId: String
    var name: String
    var artworkUrl: String?
    var artworkPool: [String]
    var setCount: Int
    var cardCount: Int
    var firstRelease: String?
    var lastRelease: String?
    var language: String = "en"

    var id: String { seriesId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seriesId = try c.decode(String.self, forKey: .seriesId)
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "en"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        artworkUrl = try c.decodeIfPresent(String.self, forKey: .artworkUrl)
        artworkPool = try c.decodeIfPresent([String].self, forKey: .artworkPool) ?? []
        setCount = try c.decodeIfPresent(Int.self, forKey: .setCount) ?? 0
        cardCount = try c.decodeIfPresent(Int.self, forKey: .cardCount) ?? 0
        firstRelease = try c.decodeIfPresent(String.self, forKey: .firstRelease)
        lastRelease = try c.decodeIfPresent(String.self, forKey: .lastRelease)
    }

    init(seriesId: String, name: String, artworkUrl: String? = nil, artworkPool: [String] = [], setCount: Int = 0, cardCount: Int = 0,
         firstRelease: String? = nil, lastRelease: String? = nil, language: String = "en") {
        self.seriesId = seriesId
        self.language = language
        self.name = name
        self.artworkUrl = artworkUrl
        self.artworkPool = artworkPool
        self.setCount = setCount
        self.cardCount = cardCount
        self.firstRelease = firstRelease
        self.lastRelease = lastRelease
    }

    /// The admin's pick, else a stable card from the pool so the tile doesn't change between launches.
    var artwork: URL? {
        if let artworkUrl, let url = URL(string: artworkUrl) { return url }
        guard !artworkPool.isEmpty else { return nil }
        let index = seriesId.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff } % artworkPool.count
        return URL(string: artworkPool[index])
    }
}

/// Where a set's cards came from. Only `server` cards can be synced to the Dex server today.
enum CatalogSource: String, Codable, Hashable {
    case server, pokemontcgio, tcgdex
}

struct CardSet: Codable, Hashable, Identifiable {
    var setId: String
    var name: String
    var seriesId: String
    var seriesName: String
    var printedTotal: Int
    var total: Int
    var releaseDate: String?
    var ptcgoCode: String
    var symbolUrl: String?
    var logoUrl: String?
    var source: CatalogSource = .server
    var language: String = "en"

    var id: String { setId }
    /// The code printed on cards ("PRE", "SVI"), or the set id.
    var code: String { ptcgoCode.isEmpty ? CatalogLanguage.bare(setId) : ptcgoCode }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        setId = try c.decode(String.self, forKey: .setId)
        source = try c.decodeIfPresent(CatalogSource.self, forKey: .source) ?? .server
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "en"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        seriesId = try c.decodeIfPresent(String.self, forKey: .seriesId) ?? ""
        seriesName = try c.decodeIfPresent(String.self, forKey: .seriesName) ?? ""
        printedTotal = try c.decodeIfPresent(Int.self, forKey: .printedTotal) ?? 0
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        releaseDate = try c.decodeIfPresent(String.self, forKey: .releaseDate)
        ptcgoCode = try c.decodeIfPresent(String.self, forKey: .ptcgoCode) ?? ""
        symbolUrl = try c.decodeIfPresent(String.self, forKey: .symbolUrl)
        logoUrl = try c.decodeIfPresent(String.self, forKey: .logoUrl)
    }

    init(setId: String, name: String, seriesId: String, seriesName: String, printedTotal: Int, total: Int, releaseDate: String? = nil,
         ptcgoCode: String = "", symbolUrl: String? = nil, logoUrl: String? = nil, source: CatalogSource = .server, language: String = "en") {
        self.setId = setId
        self.source = source
        self.language = language
        self.name = name
        self.seriesId = seriesId
        self.seriesName = seriesName
        self.printedTotal = printedTotal
        self.total = total
        self.releaseDate = releaseDate
        self.ptcgoCode = ptcgoCode
        self.symbolUrl = symbolUrl
        self.logoUrl = logoUrl
    }
}

struct MarketValue: Codable, Hashable {
    var amount: Double
    var currency: String
    var source: String?
}

struct Card: Codable, Hashable, Identifiable {
    struct Images: Codable, Hashable {
        var small: String?
        var large: String?
    }

    var cardId: String
    var name: String
    var setId: String
    var setName: String
    var seriesId: String
    var seriesName: String
    var number: String
    var rarity: String
    var supertype: String
    var subtypes: [String]
    var types: [String]
    var artist: String
    var flavorText: String
    var nationalPokedexNumbers: [Int]
    var language: String
    var images: Images
    var marketValue: MarketValue?
    var prices: JSONValue
    var links: JSONValue
    /// TCGdex cards arrive slim; true once the full card (rarity, prices) was fetched.
    var enriched = false

    var id: String { cardId }
    var smallImage: URL? { (images.small ?? images.large).flatMap(URL.init(string:)) }
    var largeImage: URL? { (images.large ?? images.small).flatMap(URL.init(string:)) }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cardId = try c.decode(String.self, forKey: .cardId)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        setId = try c.decodeIfPresent(String.self, forKey: .setId) ?? ""
        setName = try c.decodeIfPresent(String.self, forKey: .setName) ?? ""
        seriesId = try c.decodeIfPresent(String.self, forKey: .seriesId) ?? ""
        seriesName = try c.decodeIfPresent(String.self, forKey: .seriesName) ?? ""
        number = try c.decodeIfPresent(String.self, forKey: .number) ?? ""
        rarity = try c.decodeIfPresent(String.self, forKey: .rarity) ?? ""
        supertype = try c.decodeIfPresent(String.self, forKey: .supertype) ?? ""
        subtypes = try c.decodeIfPresent([String].self, forKey: .subtypes) ?? []
        types = try c.decodeIfPresent([String].self, forKey: .types) ?? []
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        flavorText = try c.decodeIfPresent(String.self, forKey: .flavorText) ?? ""
        nationalPokedexNumbers = try c.decodeIfPresent([Int].self, forKey: .nationalPokedexNumbers) ?? []
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "en"
        images = try c.decodeIfPresent(Images.self, forKey: .images) ?? Images()
        // Once a card was filled in, an empty picture means none was found; don't guess again.
        let filledIn = try c.decodeIfPresent(Bool.self, forKey: .enriched) ?? false
        if images.small == nil, images.large == nil, !filledIn,
           let guess = TCGdex.guessedImage(cardId: cardId, setId: setId, seriesId: seriesId, number: number) {
            images = Images(small: "\(guess)/low.webp", large: "\(guess)/high.webp")
        }
        marketValue = try? c.decodeIfPresent(MarketValue.self, forKey: .marketValue)
        prices = try c.decodeIfPresent(JSONValue.self, forKey: .prices) ?? .object([:])
        links = try c.decodeIfPresent(JSONValue.self, forKey: .links) ?? .object([:])
        enriched = try c.decodeIfPresent(Bool.self, forKey: .enriched) ?? false
    }

    init(cardId: String, name: String, setId: String, setName: String, seriesId: String, seriesName: String, number: String,
         rarity: String = "", supertype: String = "Pokémon", subtypes: [String] = [], types: [String] = [], artist: String = "",
         flavorText: String = "", nationalPokedexNumbers: [Int] = [], language: String = "en", images: Images = Images(),
         marketValue: MarketValue? = nil, prices: JSONValue = .object([:]), links: JSONValue = .object([:])) {
        self.cardId = cardId
        self.name = name
        self.setId = setId
        self.setName = setName
        self.seriesId = seriesId
        self.seriesName = seriesName
        self.number = number
        self.rarity = rarity
        self.supertype = supertype
        self.subtypes = subtypes
        self.types = types
        self.artist = artist
        self.flavorText = flavorText
        self.nationalPokedexNumbers = nationalPokedexNumbers
        self.language = language
        self.images = images
        self.marketValue = marketValue
        self.prices = prices
        self.links = links
    }

    /// The headline figure, picking the preferred feed when the card carries both (values are never converted).
    func value(preferring source: PriceSource) -> MarketValue? {
        let cardmarket = prices.object?["cardmarket"]?.object?["trendPrice"]?.double.map { MarketValue(amount: $0, currency: "EUR", source: "cardmarket") }
        let tcgplayer = prices.object?["tcgplayer"]?.object?.values.compactMap { $0.object?["market"]?.double }.max()
            .map { MarketValue(amount: $0, currency: "USD", source: "tcgplayer") }
        switch source {
        case .cardmarket: return cardmarket ?? tcgplayer ?? marketValue
        case .tcgplayer: return tcgplayer ?? cardmarket ?? marketValue
        }
    }

    /// Every price line the card carries, for the detail view.
    var priceRows: [(label: String, amount: Double, currency: String)] {
        var rows: [(String, Double, String)] = []
        let p = prices.object ?? [:]
        if let cm = p["cardmarket"]?.object {
            if let v = cm["trendPrice"]?.double { rows.append((String(localized: "Cardmarket trend"), v, "EUR")) }
            if let v = cm["averageSellPrice"]?.double { rows.append((String(localized: "Cardmarket average"), v, "EUR")) }
            if let v = cm["lowPrice"]?.double { rows.append((String(localized: "Cardmarket low"), v, "EUR")) }
        }
        for (variant, v) in (p["tcgplayer"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            if let market = v.object?["market"]?.double { rows.append(("TCGplayer · \(variant)", market, "USD")) }
        }
        return rows
    }
}

/// The slim copy of every card the device searches, so the whole catalog never has to be in memory.
struct CardSummary: Codable, Hashable, Identifiable {
    var cardId: String
    var name: String
    var searchName: String
    var number: String
    var setId: String
    var seriesId: String
    var rarity: String
    var types: [String]
    var image: String?
    var language: String = "en"

    var id: String { cardId }

    init(_ card: Card) {
        language = card.language
        cardId = card.cardId
        name = card.name
        searchName = Self.searchName(card.name)
        number = card.number
        setId = card.setId
        seriesId = card.seriesId
        rarity = card.rarity
        types = card.types
        image = card.images.small ?? card.images.large
    }

    /// Japanese, Korean and Chinese names also carry the English Pokémon name, so "Riolu" finds "リオル".
    static func searchName(_ name: String) -> String {
        Normalize.name((SpeciesNames.english(in: name) + [name]).joined(separator: " "))
    }
}

/// Pokémon names in Japanese, Korean and Chinese mapped to English (`design/species.py`, from PokeAPI).
enum SpeciesNames {
    private static let table: [String: String] = {
        guard let url = Bundle.main.url(forResource: "SpeciesNames", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()

    /// The English names of the Pokémon inside a card name ("メガルカリオex" → Lucario); empty for Latin names.
    static func english(in name: String) -> [String] {
        guard name.unicodeScalars.contains(where: { $0.value > 0x2E7F }) else { return [] }
        let chars = Array(name)
        var found: [(range: Range<Int>, english: String)] = []
        for i in chars.indices {
            for length in stride(from: min(8, chars.count - i), through: 2, by: -1) {
                if let english = table[String(chars[i..<(i + length)])] {
                    found.append((i..<(i + length), english))
                    break
                }
            }
        }
        // A name inside a longer one ("ミュウ" in "ミュウツー") is part of it, not a second Pokémon.
        let kept = found.filter { f in !found.contains { $0.range.count > f.range.count && $0.range.clamped(to: f.range) == f.range } }
        var seen = Set<String>()
        return kept.map(\.english).filter { seen.insert($0).inserted }
    }
}

enum Normalize {
    /// The server's `normalizeName`: lowercase, accents stripped, anything else a single space.
    static func name(_ s: String) -> String {
        let folded = s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        var space = false
        for scalar in folded.unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                if space, !out.isEmpty { out.append(" ") }
                space = false
                out.unicodeScalars.append(scalar)
            } else {
                space = true
            }
        }
        return out
    }

    /// The server's `numberSortKey`, for cards a set file didn't keep in order.
    static func numberSortKey(_ number: String) -> String {
        let raw = number.trimmingCharacters(in: .whitespaces).uppercased()
        let prefix = raw.prefix { !$0.isNumber }
        let rest = raw.dropFirst(prefix.count)
        let digits = rest.prefix { $0.isNumber }
        let suffix = rest.dropFirst(digits.count)
        let padded = String(repeating: "0", count: max(0, 6 - digits.count)) + (digits.isEmpty ? "0" : digits)
        return prefix.padding(toLength: max(4, prefix.count), withPad: " ", startingAt: 0) + padded + suffix
    }
}

/// `owned / total`, the server's `withProgress`: 99% until truly complete, 1% once anything is owned.
struct Progress: Hashable {
    var owned: Int
    var total: Int

    var pct: Int {
        guard total > 0 else { return 0 }
        var p = Int((Double(owned) / Double(total) * 100).rounded())
        if p >= 100, owned < total { p = 99 }
        if p == 0, owned > 0 { p = 1 }
        return p
    }

    var fraction: Double { total > 0 ? min(1, Double(owned) / Double(total)) : 0 }
    var complete: Bool { total > 0 && owned >= total }
}
