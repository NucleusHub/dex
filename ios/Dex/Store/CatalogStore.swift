import Foundation
import Observation

/// The device's copy of the global catalog: every series, set and card, kept in Application Support so browsing
/// and search work offline and with the server down.
///
/// Filled from three places, in order: the Dex server (English, what sync understands), pokemontcg.io for English
/// sets the server doesn't have yet (or everything, without a server), and TCGdex for the languages switched on.
///
/// On disk: `series.json`, `sets.json`, `index.json` (a `CardSummary` per card, for search) and
/// `cards/<setId>.json` with each set's full cards in collector-number order.
@MainActor
@Observable
final class CatalogStore {
    enum Status: Equatable {
        case idle
        case downloading(done: Int, total: Int)
        case failed(String)
    }

    private(set) var series: [Series] = []
    private(set) var setsBySeries: [String: [CardSet]] = [:]
    private(set) var setsByID: [String: CardSet] = [:]
    private(set) var summaries: [CardSummary] = []
    private(set) var status: Status = .idle
    private(set) var updatedAt: Date?
    private(set) var loaded = false
    /// The server has no cards yet: an admin has to fill its card database first.
    private(set) var serverEmpty = false
    /// Sets that came from pokemontcg.io because the server doesn't have them (yet).
    var upstreamOnlyCount: Int { setsByID.values.filter { $0.source == .pokemontcgio }.count }

    @ObservationIgnored private var summaryByID: [String: CardSummary] = [:]
    /// Cards added by hand, from the collection document; merged into lookups and search, never written to disk here.
    @ObservationIgnored private var custom: [String: Card] = [:]
    @ObservationIgnored private var scanIndex: ScanIndex?
    @ObservationIgnored private var cardCache: [String: [Card]] = [:]
    @ObservationIgnored private var cacheOrder: [String] = []
    @ObservationIgnored private let root: URL
    @ObservationIgnored private var running: Task<Void, Never>?

    private static let parallel = 4
    private static let cacheLimit = 12

    init(root: URL = CatalogStore.defaultRoot) {
        self.root = root
    }

    nonisolated static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "catalog", directoryHint: .isDirectory)
    }

    var isEmpty: Bool { series.isEmpty }
    var totalCards: Int { series.reduce(0) { $0 + $1.cardCount } }
    var setCount: Int { setsByID.count }
    var isDownloading: Bool { if case .downloading = status { true } else { false } }
    /// Languages present in the copy, English first.
    var languages: [String] {
        let present = Set(series.map(\.language))
        return ["en"].filter(present.contains) + CatalogLanguage.allCases.map(\.rawValue).filter(present.contains)
    }

    func sets(in seriesId: String) -> [CardSet] { setsBySeries[seriesId] ?? [] }

    struct ScanIndex {
        var byNumber: [String: [CardSummary]]
        var byName: [String: [CardSummary]]
    }

    /// Cards by collector number and by name, so the scanner doesn't walk the whole catalog for every frame.
    var scanLookup: ScanIndex {
        if let scanIndex { return scanIndex }
        let built = ScanIndex(byNumber: Dictionary(grouping: summaries) { Self.trimNumber($0.number) },
                              byName: Dictionary(grouping: summaries.filter { !$0.searchName.isEmpty }, by: \.searchName))
        scanIndex = built
        return built
    }
    func set(_ setId: String) -> CardSet? { setsByID[setId] }
    func seriesInfo(_ seriesId: String) -> Series? { series.first { $0.seriesId == seriesId } }
    func summary(_ cardId: String) -> CardSummary? { summaryByID[cardId] }
    func series(language: String) -> [Series] { series.filter { $0.language == language } }

    /// Whether the Dex server knows this card, so sync may send it.
    func isServerCard(_ cardId: String) -> Bool {
        if HandAdded.contains(cardId) { return false }
        guard let setId = summaryByID[cardId]?.setId else { return TCGdex.ref(cardId) == nil }
        return setsByID[setId]?.source == .server
    }

    // MARK: Cards added by hand

    func setCustom(_ cards: [String: Card]) {
        guard cards != custom else { return }
        for id in custom.keys where cards[id] == nil { summaryByID[id] = nil }
        custom = cards
        for c in cards.values { summaryByID[c.cardId] = CardSummary(c) }
    }

    /// The catalog card a hand-added one stands for: same language, set code (as printed or the set's id) and number.
    func catalogMatch(language: String, setCode: String, number: String) -> CardSummary? {
        let code = setCode.trimmingCharacters(in: .whitespaces).lowercased(), n = Self.trimNumber(number.trimmingCharacters(in: .whitespaces))
        guard !code.isEmpty, !n.isEmpty else { return nil }
        let sets = Set(setsByID.values.filter {
            $0.language == language && (CatalogLanguage.bare($0.setId).lowercased() == code || $0.ptcgoCode.lowercased() == code)
        }.map(\.setId))
        guard !sets.isEmpty else { return nil }
        return scanLookup.byNumber[n]?.first { sets.contains($0.setId) }
    }

    // MARK: Loading from disk

    func load() async {
        guard !loaded else { return }
        let root = root
        let snapshot = await Task.detached(priority: .userInitiated) { Self.read(root) }.value
        apply(snapshot)
        loaded = true
    }

    private struct Snapshot: Sendable {
        var series: [Series] = []
        var sets: [CardSet] = []
        var summaries: [CardSummary] = []
        var updatedAt: Date?
    }

    private nonisolated static func read(_ root: URL) -> Snapshot {
        let dec = JSONDecoder()
        func load<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
            (try? Data(contentsOf: root.appending(path: name))).flatMap { try? dec.decode(T.self, from: $0) }
        }
        // series.json: only a download writes it, while every price refresh rewrites the index.
        let updated = (try? FileManager.default.attributesOfItem(atPath: root.appending(path: "series.json").path()))?[.modificationDate] as? Date
        return Snapshot(series: load("series.json", [Series].self) ?? [], sets: load("sets.json", [CardSet].self) ?? [],
                        summaries: load("index.json", [CardSummary].self) ?? [], updatedAt: updated)
    }

    private func apply(_ s: Snapshot) {
        var s = s
        // Indexes saved before international names carried English aliases.
        for i in s.summaries.indices where s.summaries[i].language != "en" {
            s.summaries[i].searchName = CardSummary.searchName(s.summaries[i].name)
            let c = s.summaries[i]
            if c.image == nil, let guess = TCGdex.guessedImage(cardId: c.cardId, setId: c.setId, seriesId: c.seriesId, number: c.number) {
                s.summaries[i].image = "\(guess)/low.webp"
            }
        }
        series = s.series.sorted { ($0.lastRelease ?? "") > ($1.lastRelease ?? "") }
        setsByID = Dictionary(s.sets.map { ($0.setId, $0) }, uniquingKeysWith: { a, _ in a })
        setsBySeries = Dictionary(grouping: s.sets, by: \.seriesId).mapValues { $0.sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") } }
        summaries = s.summaries
        summaryByID = Dictionary(s.summaries.map { ($0.cardId, $0) }, uniquingKeysWith: { a, _ in a })
        for c in custom.values { summaryByID[c.cardId] = CardSummary(c) }
        scanIndex = nil
        updatedAt = s.updatedAt
        cardCache = [:]
        cacheOrder = []
    }

    // MARK: Cards

    func cards(in setId: String) async -> [Card]? {
        if setId == HandAdded.setId { return custom.values.sorted { $0.name < $1.name } }
        if let hit = cardCache[setId] { return hit }
        let url = cardsURL(setId)
        let cards = await Task.detached(priority: .userInitiated) { () -> [Card]? in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Card].self, from: $0) }
        }.value
        // A `replace` may have landed while the file was being read.
        if let newer = cardCache[setId] { return newer }
        if let cards { remember(setId, cards) }
        return cards
    }

    func card(_ cardId: String) async -> Card? {
        guard let setId = summaryByID[cardId]?.setId else { return nil }
        return await cards(in: setId)?.first { $0.cardId == cardId }
    }

    func cards(_ ids: [String]) async -> [String: Card] {
        var out: [String: Card] = [:]
        let bySet = Dictionary(grouping: ids.compactMap { summaryByID[$0] }, by: \.setId)
        for (setId, wanted) in bySet {
            let want = Set(wanted.map(\.cardId))
            for card in await cards(in: setId) ?? [] where want.contains(card.cardId) { out[card.cardId] = card }
        }
        return out
    }

    /// A TCGdex card with its details filled in, fetched once and kept in its set file. Offline it stays slim.
    func enriched(_ card: Card) async -> Card {
        guard card.source == .tcgdex, !card.enriched, let full = try? await TCGdex.card(card.cardId, base: card) else { return card }
        await replace([full])
        return full
    }

    /// Fills in every slim TCGdex card of a set at once (pictures, elements, rarity, prices), so its grid and filters
    /// are complete. Runs once per set; cards that fail stay slim and are tried again next time.
    func enrichSet(_ setId: String) async -> [Card]? {
        guard !enriching.contains(setId), let cards = await cards(in: setId) else { return nil }
        let slim = cards.filter { $0.source == .tcgdex && !$0.enriched }
        guard !slim.isEmpty else { return nil }
        enriching.insert(setId)
        defer { enriching.remove(setId) }
        var full: [Card] = []
        await withTaskGroup(of: Card?.self) { group in
            var queue = slim.makeIterator()
            for _ in 0..<6 { if let c = queue.next() { group.addTask { try? await TCGdex.card(c.cardId, base: c) } } }
            for await done in group {
                if let done { full.append(done) }
                if let c = queue.next() { group.addTask { try? await TCGdex.card(c.cardId, base: c) } }
            }
        }
        guard !full.isEmpty else { return nil }
        await replace(full)
        return await self.cards(in: setId)
    }

    @ObservationIgnored private var enriching: Set<String> = []

    /// Writes changed cards (fresh prices, enrichment) back into their set files and the search index.
    func replace(_ changed: [Card]) async {
        var reindex = false
        for (setId, group) in Dictionary(grouping: changed, by: \.setId) where setId != HandAdded.setId {
            guard var cards = await cards(in: setId) else { continue }
            let byID = Dictionary(group.map { ($0.cardId, $0) }, uniquingKeysWith: { _, b in b })
            cards = cards.map { byID[$0.cardId] ?? $0 }
            remember(setId, cards)
            for c in group {
                let summary = CardSummary(c)
                if summaryByID[c.cardId] != summary { reindex = true }
                summaryByID[c.cardId] = summary
            }
            await writeInOrder(cards, to: cardsURL(setId))
        }
        // The index holds no prices, so most refreshes leave it (thousands of cards) alone.
        guard reindex else { return }
        summaries = summaries.map { summaryByID[$0.cardId] ?? $0 }
        scanIndex = nil
        await writeInOrder(summaries, to: root.appending(path: "index.json"))
    }

    @ObservationIgnored private var lastWrite: Task<Void, Never>?

    /// Overlapping writes of one file must land in the order they were made.
    private func writeInOrder<T: Encodable & Sendable>(_ value: T, to url: URL) async {
        let previous = lastWrite
        let task = Task.detached(priority: .utility) {
            await previous?.value
            try? JSONEncoder().encode(value).write(to: url, options: .atomic)
        }
        lastWrite = task
        await task.value
    }

    private func remember(_ setId: String, _ cards: [Card]) {
        cardCache[setId] = cards
        cacheOrder.removeAll { $0 == setId }
        cacheOrder.append(setId)
        while cacheOrder.count > Self.cacheLimit { cardCache[cacheOrder.removeFirst()] = nil }
    }

    // MARK: Search

    struct Filter: Equatable {
        enum Owned: String, CaseIterable { case all, owned, missing }
        var query = ""
        var seriesId: String?
        var rarity: String?
        var type: String?
        var language: String?
        var owned: Owned = .all

        var isEmpty: Bool { query.trimmingCharacters(in: .whitespaces).isEmpty && seriesId == nil && rarity == nil && type == nil }
    }

    /// What a query asks for: a name, a collector number, `N/T` (number over printed total), or a set code
    /// with a number (`pre 124`, `SVI 25/198`, `M2 013`).
    struct Query: Equatable {
        var name = ""
        /// The name words as typed, for scripts `Normalize.name` drops (Japanese, Korean, Chinese, Thai).
        var raw = ""
        var number: String?
        var printedTotal: Int?
        var setIDs: Set<String>?
        /// The set code as typed, which is all a hand-added card has.
        var code: String?
        /// Just a number: it may be a collector number or part of a name ("Porygon2").
        var isNumberOnly = false
    }

    func parse(_ text: String) -> Query {
        let q = text.trimmingCharacters(in: .whitespaces)
        var out = Query()
        let tokens = q.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var rest = tokens
        // "N/T" anywhere.
        if let i = rest.firstIndex(where: { $0.range(of: #"^[A-Za-z]{0,4}\d{1,4}[A-Za-z]?/\d{1,4}$"#, options: .regularExpression) != nil }) {
            let parts = rest[i].split(separator: "/")
            out.number = Self.trimNumber(String(parts[0]))
            out.printedTotal = Int(parts[1])
            rest.remove(at: i)
        }
        // A leading set code followed by a number: "pre 124", "sv3pt5 25".
        if rest.count >= 1, out.setIDs == nil {
            let code = rest[0].lowercased()
            var matches = Set(setsByID.values.filter { $0.code.lowercased() == code || CatalogLanguage.bare($0.setId).lowercased() == code }.map(\.setId))
            if custom.values.contains(where: { $0.setName.lowercased() == code }) { matches.insert(HandAdded.setId) }
            if !matches.isEmpty, rest.count == 1 ? out.number != nil : rest[1].range(of: #"^[A-Za-z]{0,4}\d{1,4}[A-Za-z]?$"#, options: .regularExpression) != nil {
                out.setIDs = matches
                out.code = code
                if rest.count >= 2 { out.number = Self.trimNumber(rest[1]); rest.removeFirst(2) } else { rest.removeFirst() }
            }
        }
        // A lone collector number.
        if out.number == nil, rest.count == 1, rest[0].range(of: #"^[A-Za-z]{0,3}\d{1,4}[A-Za-z]?$"#, options: .regularExpression) != nil,
           rest[0].contains(where: \.isNumber) {
            out.number = Self.trimNumber(rest[0])
            out.name = Normalize.name(rest[0])
            out.isNumberOnly = true
            return out
        }
        out.raw = rest.joined(separator: " ")
        out.name = Normalize.name(out.raw)
        return out
    }

    nonisolated static func trimNumber(_ s: String) -> String {
        let lower = s.lowercased()
        let prefix = lower.prefix { !$0.isNumber }
        let digits = lower.dropFirst(prefix.count).drop { $0 == "0" }
        return String(prefix) + (digits.isEmpty && lower.contains("0") ? "0" : String(digits))
    }

    func search(_ filter: Filter, owned: (String) -> Bool, limit: Int = 300) -> (results: [CardSummary], total: Int) {
        guard !filter.isEmpty else { return ([], 0) }
        let query = parse(filter.query)
        var results: [CardSummary] = []
        var total = 0
        for s in summaries + custom.values.map(CardSummary.init) {
            if let id = filter.seriesId, s.seriesId != id { continue }
            if let r = filter.rarity, s.rarity != r { continue }
            if let t = filter.type, !s.types.contains(t) { continue }
            if let l = filter.language, s.language != l { continue }
            if let ids = query.setIDs, !ids.contains(s.setId) { continue }
            if s.setId == HandAdded.setId, let code = query.code, custom[s.cardId]?.setName.lowercased() != code { continue }
            if let pt = query.printedTotal, setsByID[s.setId]?.printedTotal != pt { continue }
            let numberHit = query.number.map { Self.trimNumber(s.number) == $0 } ?? false
            if query.isNumberOnly {
                // A bare number also matches names containing it ("Porygon2").
                guard numberHit || (!query.name.isEmpty && s.searchName.contains(query.name)) else { continue }
            } else {
                if query.number != nil, !numberHit { continue }
                if !query.raw.isEmpty {
                    let hit = query.name.isEmpty ? s.name.localizedCaseInsensitiveContains(query.raw) : s.searchName.contains(query.name)
                    if !hit { continue }
                }
            }
            switch filter.owned {
            case .all: break
            case .owned: guard owned(s.cardId) else { continue }
            case .missing: guard !owned(s.cardId) else { continue }
            }
            total += 1
            if results.count < limit { results.append(s) }
        }
        return (results, total)
    }

    var rarities: [String] { Array(Set(summaries.map(\.rarity).filter { !$0.isEmpty })).sorted() }
    var types: [String] { Array(Set(summaries.flatMap(\.types))).sorted() }

    // MARK: Downloading

    private struct SeriesDetail: Decodable { var series: Series; var sets: [CardSet] }
    private struct SetDetail: Decodable { var cards: [Card] }
    private struct ServerState: Decodable { var empty: Bool? }

    /// One set to fetch, from wherever it lives.
    private enum Job {
        case server(CardSet)
        case upstream(CardSet)
        case tcgdex(CatalogLanguage, String)
        case tcgdexEnglish(String)
    }

    /// Brings the copy up to date. Sets already complete locally are skipped unless `force`; each set is written as
    /// soon as it arrives, so a broken-off download resumes. `api` is nil without a server account.
    func download(api: DexAPI?, languages: [CatalogLanguage], force: Bool = false) async {
        let request = Request(server: api != nil, languages: languages, force: force)
        // A run that asked for less (signed out, fewer languages) doesn't answer this one.
        while let running {
            let covered = runningRequest?.covers(request) == true
            await running.value
            if covered { return }
        }
        let task = Task {
            await runDownload(api: api, languages: languages, force: force)
            running = nil
        }
        running = task
        runningRequest = request
        await task.value
    }

    struct Request {
        var server: Bool
        var languages: [CatalogLanguage]
        var force: Bool

        func covers(_ other: Request) -> Bool {
            (server || !other.server) && languages == other.languages && (force || !other.force)
        }
    }

    @ObservationIgnored private var runningRequest: Request?

    private func runDownload(api: DexAPI?, languages: [CatalogLanguage], force: Bool) async {
        status = .downloading(done: 0, total: 0)
        var problems: [String] = []
        let cardsDir = root.appending(path: "cards", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: cardsDir, withIntermediateDirectories: true)
        Self.excludeFromBackup(root)

        var counts: [String: Int] = [:]
        for summary in summaries { counts[summary.setId, default: 0] += 1 }
        func stale(_ set: CardSet) -> Bool {
            force || counts[set.setId] != set.total || !FileManager.default.fileExists(atPath: cardsURL(set.setId).path())
        }

        var sets: [String: CardSet] = [:]
        var serverSeries: [Series] = []
        var jobs: [Job] = []

        // 1. The Dex server.
        var serverOK = false
        if let api {
            do {
                serverEmpty = (try await api.get(ServerState.self, "catalog/state").empty) ?? false
                if !serverEmpty {
                    serverSeries = try await api.get([Series].self, "series")
                    for s in serverSeries {
                        for set in try await api.get(SeriesDetail.self, "series/\(Self.path(s.seriesId))").sets { sets[set.setId] = set }
                    }
                }
                serverOK = true
            } catch {
                problems.append(error.dexMessage)
            }
        }
        if !serverOK {
            // Server unreachable: keep what it gave last time rather than re-sourcing those sets elsewhere.
            for set in setsByID.values where set.source == .server { sets[set.setId] = set }
            serverSeries = series.filter { ser in ser.language == "en" && sets.values.contains { $0.seriesId == ser.seriesId && $0.source == .server } }
        }
        jobs += sets.values.filter { $0.source == .server && stale($0) && serverOK }.map(Job.server)

        // 2. English sets the server doesn't have (all of them without a server), straight from pokemontcg.io.
        do {
            for set in try await PokemonTCG.sets() where sets[set.setId] == nil {
                sets[set.setId] = set
                if stale(set) { jobs.append(.upstream(set)) }
            }
        } catch {
            for set in setsByID.values where set.source == .pokemontcgio && sets[set.setId] == nil { sets[set.setId] = set }
            if api == nil || !serverOK { problems.append(String(localized: "Couldn't reach pokemontcg.io.")) }
        }

        // 3. English sets neither the server nor pokemontcg.io has (MEP promos, trainer kits…), from TCGdex. One that's
        // only named differently shares its id or name with a set we have, so it's skipped.
        let englishSets = sets.values.filter { $0.language == "en" && TCGdex.ref($0.setId) == nil }
        let englishNames = Set(englishSets.map { Normalize.name($0.name) })
        let englishIDs = Set(englishSets.map(\.setId))
        let englishSeries = Dictionary(englishSets.map { (Normalize.name($0.seriesName), (id: $0.seriesId, name: $0.seriesName)) },
                                       uniquingKeysWith: { a, _ in a })
        do {
            for brief in try await TCGdex.sets(code: "en")
            where !TCGdex.isPocket(brief.id) && !englishIDs.contains(brief.id) && !englishNames.contains(Normalize.name(brief.name)) {
                let id = TCGdex.englishPrefix + brief.id
                if let known = setsByID[id], !force, counts[id] == known.total, counts[id] ?? 0 > 0 {
                    sets[id] = known
                } else {
                    jobs.append(.tcgdexEnglish(brief.id))
                }
            }
        } catch {
            for set in setsByID.values where set.setId.hasPrefix(TCGdex.englishPrefix) { sets[set.setId] = set }
        }

        // 4. Other languages from TCGdex; a set's details come with its cards.
        for lang in languages {
            do {
                for brief in try await TCGdex.sets(lang) {
                    let id = lang.prefixed(brief.id)
                    // The server syncs this language too: its copy wins, so the cards sync.
                    if sets[id]?.source == .server { continue }
                    if let known = setsByID[id], !force, counts[id] == known.total, counts[id] ?? 0 > 0 {
                        sets[id] = known
                    } else {
                        jobs.append(.tcgdex(lang, brief.id))
                    }
                }
            } catch {
                for set in setsByID.values where set.language == lang.rawValue { sets[set.setId] = set }
                problems.append(String(localized: "Couldn't reach TCGdex for \(lang.title)."))
            }
        }

        status = .downloading(done: 0, total: jobs.count)
        var done = 0
        var fetched: [String: [Card]] = [:]
        await withTaskGroup(of: (CardSet, [Card])?.self) { group in
            var queue = jobs.makeIterator()
            func next() {
                guard let job = queue.next() else { return }
                group.addTask { @MainActor in
                    do {
                        let (set, cards): (CardSet, [Card])
                        switch job {
                        case .server(let s): (set, cards) = (s, try await api!.get(SetDetail.self, "sets/\(Self.path(s.setId))").cards)
                        case .upstream(let s): (set, cards) = (s, try await PokemonTCG.cards(in: s))
                        case .tcgdex(let lang, let id): (set, cards) = try await TCGdex.set(lang, id)
                        case .tcgdexEnglish(let id): (set, cards) = try await TCGdex.set(code: "en", id, series: englishSeries)
                        }
                        try await Self.write(cards, to: self.cardsURL(set.setId))
                        return (set, cards)
                    } catch {
                        return nil
                    }
                }
            }
            for _ in 0..<Self.parallel { next() }
            while let result = await group.next() {
                if let (set, cards) = result {
                    fetched[set.setId] = cards
                    sets[set.setId] = set
                } else {
                    problems.append(String(localized: "Some sets couldn't be downloaded. Try again to fetch just those."))
                }
                done += 1
                status = .downloading(done: done, total: jobs.count)
                next()
            }
        }

        // Sets whose download failed this time and never succeeded before have no cards; leave them out.
        let previous = Dictionary(grouping: summaries, by: \.setId)
        // Sets listed without any cards yet (common on TCGdex) stay out until they have some.
        let allSets = sets.values.filter { !(fetched[$0.setId]?.isEmpty ?? true) || previous[$0.setId] != nil }
        var index: [CardSummary] = []
        for set in allSets {
            if let cards = fetched[set.setId] { index += cards.map(CardSummary.init) } else { index += previous[set.setId] ?? [] }
        }
        let allSeries = Self.series(for: allSets, server: serverSeries)
        guard !allSets.isEmpty || isEmpty else {
            status = .failed(problems.first ?? String(localized: "Couldn't update the catalog."))
            return
        }
        try? await Self.write(allSeries, to: root.appending(path: "series.json"))
        try? await Self.write(allSets, to: root.appending(path: "sets.json"))
        try? await Self.write(index, to: root.appending(path: "index.json"))
        apply(Snapshot(series: allSeries, sets: allSets, summaries: index, updatedAt: Date()))
        status = problems.isEmpty ? .idle : .failed(Array(Set(problems)).sorted().joined(separator: " "))
    }

    /// The server's series as it sent them, grown by any sets the device added to them; new series for the rest,
    /// built the way the server's `rebuildSeries` does.
    private static func series(for sets: [CardSet], server: [Series]) -> [Series] {
        var out = Dictionary(server.map { ($0.seriesId, $0) }, uniquingKeysWith: { a, _ in a })
        for (seriesId, group) in Dictionary(grouping: sets, by: \.seriesId) {
            let dates = group.compactMap(\.releaseDate).sorted()
            if var s = out[seriesId] {
                let extra = group.filter { $0.source != .server }
                guard !extra.isEmpty else { continue }
                s.setCount = group.count
                s.cardCount = group.reduce(0) { $0 + $1.total }
                s.lastRelease = max(s.lastRelease ?? "", dates.last ?? "")
                s.artworkPool += extra.compactMap(\.logoUrl)
                out[seriesId] = s
            } else {
                let first = group[0]
                out[seriesId] = Series(seriesId: seriesId, name: first.seriesName.isEmpty ? seriesId : first.seriesName,
                                       artworkPool: group.sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") }.compactMap(\.logoUrl),
                                       setCount: group.count, cardCount: group.reduce(0) { $0 + $1.total },
                                       firstRelease: dates.first, lastRelease: dates.last, language: first.language)
            }
        }
        // Series the server lists that have no sets left here (failed downloads) are dropped.
        let withSets = Set(sets.map(\.seriesId))
        return out.values.filter { withSets.contains($0.seriesId) }
    }

    func deleteCopy() {
        try? FileManager.default.removeItem(at: root)
        apply(Snapshot())
    }

    /// Drops one language's sets, e.g. when it's switched off.
    func removeLanguage(_ lang: CatalogLanguage) async {
        let keep = setsByID.values.filter { $0.language != lang.rawValue }
        for set in setsByID.values where set.language == lang.rawValue { try? FileManager.default.removeItem(at: cardsURL(set.setId)) }
        let snapshot = Snapshot(series: series.filter { $0.language != lang.rawValue }, sets: keep,
                                summaries: summaries.filter { $0.language != lang.rawValue }, updatedAt: updatedAt)
        try? await Self.write(snapshot.series, to: root.appending(path: "series.json"))
        try? await Self.write(snapshot.sets, to: root.appending(path: "sets.json"))
        try? await Self.write(snapshot.summaries, to: root.appending(path: "index.json"))
        apply(snapshot)
    }

    var diskSize: Int64 {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e { total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }

    // MARK: Plumbing

    private func cardsURL(_ setId: String) -> URL {
        root.appending(path: "cards").appending(path: "\(Self.safe(setId)).json")
    }

    private nonisolated static func write<T: Encodable & Sendable>(_ value: T, to url: URL) async throws {
        try await Task.detached(priority: .utility) {
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        }.value
    }

    nonisolated static func safe(_ id: String) -> String {
        id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_").replacingOccurrences(of: ":", with: "_")
    }

    nonisolated static func path(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
    }

    private nonisolated static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var u = url
        try? u.setResourceValues(values)
    }

    func install(series: [Series], sets: [CardSet], cards: [Card]) async {
        try? FileManager.default.createDirectory(at: root.appending(path: "cards"), withIntermediateDirectories: true)
        for (setId, group) in Dictionary(grouping: cards, by: \.setId) {
            try? await Self.write(group, to: cardsURL(setId))
        }
        let index = cards.map(CardSummary.init)
        try? await Self.write(series, to: root.appending(path: "series.json"))
        try? await Self.write(sets, to: root.appending(path: "sets.json"))
        try? await Self.write(index, to: root.appending(path: "index.json"))
        apply(Snapshot(series: series, sets: sets, summaries: index, updatedAt: Date()))
        loaded = true
    }
}

extension Card {
    var source: CatalogSource { TCGdex.ref(cardId) != nil ? .tcgdex : .server }
}
