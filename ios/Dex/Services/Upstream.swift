import Foundation

/// The public card APIs the device reads directly, so the catalog and prices don't depend on the Dex server:
/// pokemontcg.io for English (the same source the server uses, same card ids) and TCGdex for other languages.
enum Upstream {
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 40
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["Accept": "application/json", "User-Agent": "Nucleus-Dex-iOS/1.0"]
        return URLSession(configuration: config)
    }()

    private struct Permanent: Error {}

    /// Retries 429/5xx. pokemontcg.io fails fast and often at random, so short jittered waits beat long backoff.
    static func get(_ url: URL, retries: Int = 8) async throws -> Data {
        var last: Error = URLError(.unknown)
        for attempt in 0...retries {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(min(400 * attempt, 3000) + Int.random(in: 0...300))) }
            do {
                let (data, response) = try await session.data(from: url)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 429 || code >= 500 { last = URLError(.badServerResponse); continue }
                // TCGdex's "no such card" is final; pokemontcg.io's random 4xx are not.
                if url.host() == TCGdex.base.host(), (400..<500).contains(code) { throw Permanent() }
                guard (200..<300).contains(code) else { throw URLError(.badServerResponse) }
                return data
            } catch is Permanent {
                throw URLError(.badServerResponse)
            } catch let e as URLError where e.code == .cancelled {
                throw e
            } catch {
                last = error
            }
        }
        throw last
    }
}

// MARK: - pokemontcg.io (English)

enum PokemonTCG {
    static let base = URL(string: "https://api.pokemontcg.io/v2")!

    private struct Page<T: Decodable>: Decodable { var data: [T]; var totalCount: Int? }

    private struct RawSet: Decodable {
        struct Images: Decodable { var symbol: String?; var logo: String? }
        var id: String
        var name: String?
        var series: String?
        var printedTotal: Int?
        var total: Int?
        var releaseDate: String?
        var ptcgoCode: String?
        var images: Images?
    }

    struct RawCard: Decodable {
        struct Images: Decodable { var small: String?; var large: String? }
        struct Market: Decodable { var url: String?; var prices: JSONValue? }
        struct RawSetRef: Decodable { var id: String; var name: String?; var series: String? }
        var id: String
        var name: String?
        var number: String?
        var rarity: String?
        var supertype: String?
        var subtypes: [String]?
        var types: [String]?
        var artist: String?
        var flavorText: String?
        var nationalPokedexNumbers: [Int]?
        var images: Images?
        var cardmarket: Market?
        var tcgplayer: Market?
        var set: RawSetRef?
    }

    private static func url(_ path: String, _ items: [String: String]) -> URL {
        var c = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        c.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }

    private static func all<T: Decodable>(_ path: String, _ items: [String: String]) async throws -> [T] {
        var out: [T] = []
        var page = 1
        while true {
            var q = items
            q["page"] = "\(page)"
            q["pageSize"] = "250"
            let p = try JSONDecoder().decode(Page<T>.self, from: try await Upstream.get(url(path, q)))
            out += p.data
            if p.data.count < 250 || out.count >= (p.totalCount ?? .max) { return out }
            page += 1
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    static func sets() async throws -> [CardSet] {
        let raw: [RawSet] = try await all("sets", [:])
        return raw.map { s in
            CardSet(setId: s.id, name: s.name ?? s.id, seriesId: Slug.series(s.series ?? ""), seriesName: s.series ?? "",
                    printedTotal: s.printedTotal ?? 0, total: s.total ?? 0, releaseDate: s.releaseDate?.replacingOccurrences(of: "/", with: "-"),
                    ptcgoCode: s.ptcgoCode ?? "", symbolUrl: s.images?.symbol, logoUrl: s.images?.logo, source: .pokemontcgio)
        }
    }

    static func cards(in set: CardSet) async throws -> [Card] {
        let raw: [RawCard] = try await all("cards", ["q": "set.id:\(set.setId)", "orderBy": "number"])
        return raw.map { card($0, set: set) }
            .sorted { Normalize.numberSortKey($0.number) < Normalize.numberSortKey($1.number) }
    }

    /// Fresh prices for many cards, keyed by card id in the catalog's `prices` shape. Sets with several wanted cards
    /// are fetched whole (one small request), the rest in batches of 8; a failed request only loses its own cards.
    /// `progress` gets each request's results as they land.
    static func prices(_ ids: [String], progress: (([String: JSONValue]) -> Void)? = nil) async -> (prices: [String: JSONValue], failed: [String]) {
        let wanted = Set(ids)
        let bySet = Dictionary(grouping: ids) { id in id.lastIndex(of: "-").map { String(id[..<$0]) } ?? id }
        var requests: [(query: String, ids: [String])] = []
        var loose: [String] = []
        for (setId, group) in bySet.sorted(by: { $0.key < $1.key }) {
            if group.count >= 3 { requests.append(("set.id:\(setId)", group)) } else { loose += group }
        }
        for i in stride(from: 0, to: loose.count, by: 8) {
            let chunk = Array(loose[i..<min(i + 8, loose.count)])
            requests.append((chunk.map { "id:\"\($0)\"" }.joined(separator: " OR "), chunk))
        }
        var out: [String: JSONValue] = [:]
        var failed: [String] = []
        for (n, request) in requests.enumerated() {
            if n > 0 { try? await Task.sleep(for: .milliseconds(200)) }
            var got: [String: JSONValue] = [:]
            do {
                let raw: [RawCard] = try await all("cards", ["q": request.query, "select": "id,cardmarket,tcgplayer"])
                for c in raw where wanted.contains(c.id) { got[c.id] = pricesJSON(c) }
            } catch {
                // The API often rejects OR queries; one card at a time usually gets through.
                for id in request.ids {
                    if let raw: [RawCard] = try? await all("cards", ["q": "id:\"\(id)\"", "select": "id,cardmarket,tcgplayer"]),
                       let c = raw.first(where: { $0.id == id }) {
                        got[id] = pricesJSON(c)
                    } else {
                        failed.append(id)
                    }
                }
            }
            out.merge(got) { _, new in new }
            if !got.isEmpty { progress?(got) }
        }
        return (out, failed)
    }

    static func card(_ c: RawCard, set: CardSet) -> Card {
        let prices = pricesJSON(c)
        return Card(cardId: c.id, name: c.name ?? "", setId: set.setId, setName: set.name, seriesId: set.seriesId, seriesName: set.seriesName,
                    number: c.number ?? "", rarity: c.rarity ?? "", supertype: c.supertype ?? "", subtypes: c.subtypes ?? [], types: c.types ?? [],
                    artist: c.artist ?? "", flavorText: c.flavorText ?? "", nationalPokedexNumbers: c.nationalPokedexNumbers ?? [],
                    images: .init(small: c.images?.small, large: c.images?.large), marketValue: PriceMath.headline(prices),
                    prices: prices, links: .object([:]))
    }

    private static func pricesJSON(_ c: RawCard) -> JSONValue {
        var o: [String: JSONValue] = [:]
        if let p = c.cardmarket?.prices { o["cardmarket"] = p }
        if let p = c.tcgplayer?.prices { o["tcgplayer"] = p }
        return .object(o)
    }
}

// MARK: - TCGdex (other languages)

/// A catalog language beyond English. Card and set ids get a `<lang>:` prefix so they never collide with English ones.
enum CatalogLanguage: String, CaseIterable, Codable, Identifiable {
    case ja, ko, zhTW = "zh-tw", zhCN = "zh-cn", th, id
    var id: String { rawValue }

    var title: String {
        switch self {
        case .ja: String(localized: "Japanese")
        case .ko: String(localized: "Korean")
        case .zhTW: String(localized: "Chinese (Traditional)")
        case .zhCN: String(localized: "Chinese (Simplified)")
        case .th: String(localized: "Thai")
        case .id: String(localized: "Indonesian")
        }
    }

    var native: String {
        switch self {
        case .ja: "日本語"
        case .ko: "한국어"
        case .zhTW: "繁體中文"
        case .zhCN: "简体中文"
        case .th: "ไทย"
        case .id: "Bahasa Indonesia"
        }
    }

    func prefixed(_ id: String) -> String { "\(rawValue):\(id)" }

    /// The language an id belongs to; nil for English ids.
    static func of(_ id: String) -> CatalogLanguage? {
        guard let colon = id.firstIndex(of: ":") else { return nil }
        return CatalogLanguage(rawValue: String(id[..<colon]))
    }

    /// "en" for English cards, `en:` ones included, otherwise the prefix.
    static func code(_ id: String) -> String { of(id)?.rawValue ?? "en" }

    static func bare(_ id: String) -> String {
        guard let colon = id.firstIndex(of: ":"), CatalogLanguage.of(id) != nil || id.hasPrefix(TCGdex.englishPrefix) else { return id }
        return String(id[id.index(after: colon)...])
    }
}

enum TCGdex {
    static let base = URL(string: "https://api.tcgdex.net/v2")!

    /// English sets pokemontcg.io doesn't have (MEP promos, trainer kits…) come from TCGdex under this prefix.
    static let englishPrefix = "en:"

    /// TCGdex's language and id for one of its cards or sets; nil for pokemontcg.io and server ids.
    static func ref(_ id: String) -> (language: String, id: String)? {
        if let lang = CatalogLanguage.of(id) { return (lang.rawValue, CatalogLanguage.bare(id)) }
        if id.hasPrefix(englishPrefix) { return ("en", String(id.dropFirst(englishPrefix.count))) }
        return nil
    }

    /// TCGdex lists many international cards without a picture that its image server still has at the usual path.
    static func guessedImage(cardId: String, setId: String, seriesId: String, number: String) -> String? {
        guard let lang = CatalogLanguage.of(cardId), let serie = seriesId.split(separator: ":", maxSplits: 1).last,
              seriesId.contains(":"), !number.isEmpty else { return nil }
        return "https://assets.tcgdex.net/\(lang.rawValue)/\(serie)/\(CatalogLanguage.bare(setId))/\(number)"
    }

    /// Ids like Japanese "SM1+" need escaping: a bare "+" in a path reads as a space and the set is never found.
    static func url(_ parts: String...) -> URL {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "+/"))
        let path = parts.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
        return URL(string: "\(base.absoluteString)/\(path)")!
    }

    /// TCG Pocket, the digital game: TCGdex lists its sets with the paper ones.
    static func isPocket(_ setId: String) -> Bool {
        setId == "P-A" || setId.range(of: #"^[AB]\d"#, options: .regularExpression) != nil
    }

    struct SetBrief: Decodable {
        struct Count: Decodable { var total: Int?; var official: Int? }
        var id: String
        var name: String
        var cardCount: Count?
    }

    private struct SetDetail: Decodable {
        struct Serie: Decodable { var id: String; var name: String }
        struct CardBrief: Decodable { var id: String; var localId: String?; var name: String?; var image: String? }
        var id: String
        var name: String
        var releaseDate: String?
        var logo: String?
        var symbol: String?
        var cardCount: SetBrief.Count?
        var serie: Serie?
        var cards: [CardBrief]?
    }

    private struct CardDetail: Decodable {
        var id: String
        var localId: String?
        var name: String?
        var image: String?
        var rarity: String?
        var category: String?
        var types: [String]?
        var illustrator: String?
        var dexId: [Int]?
        var description: String?
        var stage: String?
        var pricing: JSONValue?
    }

    static func sets(_ lang: CatalogLanguage) async throws -> [SetBrief] { try await sets(code: lang.rawValue) }

    static func sets(code: String) async throws -> [SetBrief] {
        try JSONDecoder().decode([SetBrief].self, from: try await Upstream.get(base.appending(path: "\(code)/sets")))
    }

    static func set(_ lang: CatalogLanguage, _ id: String) async throws -> (CardSet, [Card]) { try await set(code: lang.rawValue, id) }

    /// `series` puts an English set into the series Dex already has under that name, keyed by normalized name.
    static func set(code: String, _ id: String, series: [String: (id: String, name: String)] = [:]) async throws -> (CardSet, [Card]) {
        let d = try JSONDecoder().decode(SetDetail.self, from: try await Upstream.get(url(code, "sets", id)))
        if d.serie?.id == "tcgp" { return (CardSet(setId: "\(code):\(d.id)", name: d.name, seriesId: "", seriesName: "", printedTotal: 0, total: 0), []) }
        let prefixed = { (s: String) in "\(code):\(s)" }
        let known = series[Normalize.name(d.serie?.name ?? "")]
        let seriesName = known?.name ?? d.serie?.name ?? ""
        let lang = CatalogLanguage(rawValue: code)
        let set = CardSet(setId: prefixed(d.id), name: d.name, seriesId: known?.id ?? prefixed(d.serie?.id ?? "other"), seriesName: seriesName,
                          printedTotal: d.cardCount?.official ?? 0, total: d.cards?.count ?? d.cardCount?.total ?? 0, releaseDate: d.releaseDate,
                          ptcgoCode: d.id, symbolUrl: d.symbol.map { "\($0).png" }, logoUrl: d.logo.map { "\($0).png" },
                          source: .tcgdex, language: lang?.rawValue ?? "en")
        let image = { (c: SetDetail.CardBrief) in
            c.image ?? guessedImage(cardId: prefixed(c.id), setId: set.setId, seriesId: set.seriesId, number: c.localId ?? "")
        }
        let cards = (d.cards ?? []).map { c in
            Card(cardId: prefixed(c.id), name: c.name ?? "", setId: set.setId, setName: set.name, seriesId: set.seriesId,
                 seriesName: seriesName, number: c.localId ?? "", supertype: "", language: lang?.rawValue ?? "en",
                 images: .init(small: image(c).map { "\($0)/low.webp" }, large: image(c).map { "\($0)/high.webp" }))
        }
        return (set, cards)
    }

    /// The full card: rarity, types, illustrator and Cardmarket prices, which the set listing leaves out.
    static func card(_ cardId: String, base card: Card) async throws -> Card {
        guard let ref = ref(cardId) else { return card }
        let d = try JSONDecoder().decode(CardDetail.self, from: try await Upstream.get(url(ref.language, "cards", ref.id)))
        var c = card
        c.rarity = d.rarity ?? c.rarity
        c.types = d.types ?? c.types
        c.artist = d.illustrator ?? c.artist
        c.nationalPokedexNumbers = d.dexId ?? c.nationalPokedexNumbers
        c.supertype = d.category ?? c.supertype
        c.subtypes = d.stage.map { [$0] } ?? c.subtypes
        c.flavorText = d.description ?? c.flavorText
        if let image = d.image {
            c.images = .init(small: "\(image)/low.webp", large: "\(image)/high.webp")
        } else {
            // Kept empty when nothing has it, so the tile shows the placeholder instead of a broken address.
            c.images = await fallbackImages(c, product: tcgplayerProduct(d.pricing)) ?? Card.Images()
        }
        if let pricing = d.pricing { c.prices = pricesJSON(pricing) }
        c.marketValue = PriceMath.headline(c.prices)
        c.enriched = true
        return c
    }

    /// English prices for cards pokemontcg.io has none for (its newest sets carry none). TCGdex names those sets the
    /// same but numbers them its own way, so cards are matched by set name and collector number.
    /// `cards` maps our card id to (set name, collector number).
    static func englishPrices(_ cards: [String: (set: String, number: String)]) async -> [String: JSONValue] {
        guard !cards.isEmpty,
              let sets = try? JSONDecoder().decode([SetBrief].self, from: try await Upstream.get(base.appending(path: "en/sets"), retries: 3))
        else { return [:] }
        let setByName = Dictionary(sets.map { (Normalize.name($0.name), $0.id) }, uniquingKeysWith: { a, _ in a })
        // Our card id -> TCGdex card id.
        var targets: [String: String] = [:]
        for (setName, group) in Dictionary(grouping: cards, by: { Normalize.name($0.value.set) }) {
            guard let tcgdexSet = setByName[setName],
                  let d = try? JSONDecoder().decode(SetDetail.self, from: try await Upstream.get(url("en", "sets", tcgdexSet), retries: 3))
            else { continue }
            let byNumber = Dictionary((d.cards ?? []).map { (CatalogStore.trimNumber($0.localId ?? ""), $0.id) }, uniquingKeysWith: { a, _ in a })
            for (id, info) in group { if let t = byNumber[CatalogStore.trimNumber(info.number)] { targets[id] = t } }
        }
        var out: [String: JSONValue] = [:]
        await withTaskGroup(of: (String, JSONValue?).self) { group in
            var queue = targets.makeIterator()
            func next() {
                guard let (id, target) = queue.next() else { return }
                group.addTask {
                    let d = try? JSONDecoder().decode(CardDetail.self, from: try await Upstream.get(url("en", "cards", target), retries: 3))
                    return (id, d?.pricing.map(pricesJSON))
                }
            }
            for _ in 0..<4 { next() }
            while let (id, prices) = await group.next() {
                if let prices, PriceMath.headline(prices) != nil { out[id] = prices }
                next()
            }
        }
        return out
    }

    static func prices(_ cardId: String) async throws -> JSONValue? {
        guard let ref = ref(cardId) else { return nil }
        let d = try JSONDecoder().decode(CardDetail.self, from: try await Upstream.get(url(ref.language, "cards", ref.id)))
        return d.pricing.map(pricesJSON)
    }

    /// TCGdex's Cardmarket block, renamed to pokemontcg.io's keys so the rest of the app reads one shape.
    /// Pictures for cards TCGdex lists without one, tried in order: its own image server's usual path, Limitless
    /// (MEP promos, many Japanese sets), then TCGplayer's product picture. The first that exists wins.
    static func fallbackImages(_ card: Card, product: Int?) async -> Card.Images? {
        for c in imageCandidates(card, product: product) {
            guard let small = c.small.flatMap(URL.init(string:)) else { continue }
            var request = URLRequest(url: small, timeoutInterval: 10)
            request.httpMethod = "HEAD"
            if let (_, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 { return c }
        }
        return nil
    }

    static func imageCandidates(_ card: Card, product: Int?) -> [Card.Images] {
        let set = CatalogLanguage.bare(card.setId)
        let digits = card.number.allSatisfy(\.isNumber)
        let padded = digits ? String(repeating: "0", count: max(0, 3 - card.number.count)) + card.number : card.number
        let limitless = "https://limitlesstcg.nyc3.cdn.digitaloceanspaces.com"
        var candidates: [Card.Images] = []
        if let guess = guessedImage(cardId: card.cardId, setId: card.setId, seriesId: card.seriesId, number: card.number) {
            candidates.append(.init(small: "\(guess)/low.webp", large: "\(guess)/high.webp"))
        }
        switch CatalogLanguage.of(card.cardId) {
        case .ja?:
            // Limitless pads older sets' numbers (SV8_045) but not newer ones (M7_10).
            for n in Set([padded, card.number.drop { $0 == "0" }.isEmpty ? card.number : String(card.number.drop { $0 == "0" })]).sorted(by: >) {
                candidates.append(.init(small: "\(limitless)/tpc/\(set)/\(set)_\(n)_R_JP_SM.png", large: "\(limitless)/tpc/\(set)/\(set)_\(n)_R_JP_LG.png"))
            }
        case nil:
            let code = set.uppercased()
            candidates.append(.init(small: "\(limitless)/tpci/\(code)/\(code)_\(padded)_R_EN_SM.png", large: "\(limitless)/tpci/\(code)/\(code)_\(padded)_R_EN_LG.png"))
        default: break
        }
        if let product {
            candidates.append(.init(small: "https://tcgplayer-cdn.tcgplayer.com/product/\(product)_200w.jpg",
                                    large: "https://tcgplayer-cdn.tcgplayer.com/product/\(product)_in_1000x1000.jpg"))
        }
        return candidates
    }

    private static func tcgplayerProduct(_ pricing: JSONValue?) -> Int? {
        for (_, v) in pricing?.object?["tcgplayer"]?.object ?? [:] {
            if let id = v.object?["productId"]?.double, id > 0 { return Int(id) }
        }
        return nil
    }

    private static func pricesJSON(_ pricing: JSONValue) -> JSONValue {
        var o: [String: JSONValue] = [:]
        if let cm = pricing.object?["cardmarket"]?.object {
            var p: [String: JSONValue] = [:]
            for (from, to) in [("trend", "trendPrice"), ("avg", "averageSellPrice"), ("low", "lowPrice"), ("avg1", "avg1"), ("avg7", "avg7"), ("avg30", "avg30")] {
                if let v = cm[from]?.double { p[to] = .number(v) }
            }
            if !p.isEmpty { o["cardmarket"] = .object(p) }
        }
        if let tcg = pricing.object?["tcgplayer"]?.object {
            var p: [String: JSONValue] = [:]
            for (variant, v) in tcg { if let market = v.object?["marketPrice"]?.double ?? v.object?["market"]?.double { p[variant] = ["market": .number(market)] } }
            if !p.isEmpty { o["tcgplayer"] = .object(p) }
        }
        return .object(o)
    }
}

enum Slug {
    /// The server's `seriesSlug`, so a series made on the device has the id the server would give it.
    static func series(_ name: String) -> String {
        let n = Normalize.name(name).replacingOccurrences(of: " ", with: "-")
        return n.isEmpty ? "unknown" : n
    }
}

enum PriceMath {
    /// The server's `pickMarketValue`: Cardmarket trend (or average), else the highest TCGplayer market.
    static func headline(_ prices: JSONValue) -> MarketValue? {
        let p = prices.object ?? [:]
        if let cm = p["cardmarket"]?.object, let v = cm["trendPrice"]?.double ?? cm["averageSellPrice"]?.double {
            return MarketValue(amount: v, currency: "EUR", source: "cardmarket")
        }
        let markets = (p["tcgplayer"]?.object ?? [:]).values.compactMap { $0.object?["market"]?.double ?? $0.object?["mid"]?.double }
        return markets.max().map { MarketValue(amount: $0, currency: "USD", source: "tcgplayer") }
    }
}
