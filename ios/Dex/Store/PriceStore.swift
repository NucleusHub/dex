import BackgroundTasks
import Foundation
import Observation

/// One day's price of a card. Cardmarket (EUR) and TCGplayer (USD) are kept apart, never converted.
struct PricePoint: Codable, Hashable, Identifiable {
    /// `yyyy-MM-dd`, one point per day; a later check the same day replaces it.
    var day: String
    var cardmarket: Double?
    var tcgplayer: Double?
    /// Filled in from Cardmarket's 30/7/1-day averages when a card is first seen, so a chart has a shape on day one.
    var estimated = false

    var id: String { day }
    var date: Date { PriceStore.dayFormatter.date(from: day) ?? Date() }

    /// The amount in the display currency.
    @MainActor
    func value(_ source: PriceSource) -> Double? {
        amount(source).map { Money.shared.convert($0.0, from: $0.1) }
    }

    func amount(_ source: PriceSource) -> (Double, String)? {
        switch source {
        case .cardmarket: cardmarket.map { ($0, "EUR") } ?? tcgplayer.map { ($0, "USD") }
        case .tcgplayer: tcgplayer.map { ($0, "USD") } ?? cardmarket.map { ($0, "EUR") }
        }
    }
}

/// Price history for the cards you own or track, fetched straight from pokemontcg.io and TCGdex so it keeps
/// working while the Dex server is down. Refreshed on open by default, or on an interval in the background.
@MainActor
@Observable
final class PriceStore {
    enum Status: Equatable { case idle, refreshing(done: Int, total: Int), failed(String) }

    private(set) var history: [String: [PricePoint]] = [:]
    private(set) var tracked: Set<String> = []
    private(set) var lastRefresh: Date?
    private(set) var status: Status = .idle
    /// What the last full check did, for "Check now".
    private(set) var lastResult: String?
    /// Cards being checked one at a time (opened or just tracked).
    private(set) var checking: Set<String> = []

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var running: Task<Void, Never>?

    static let taskID = "com.nucleushome.dex.prices"
    /// "On every open" still waits this long between checks, so app switching doesn't hammer the APIs.
    private static let openThrottle: TimeInterval = 10 * 60
    private static let keepDays = 400

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private struct File: Codable {
        var history: [String: [PricePoint]] = [:]
        var tracked: Set<String> = []
        var lastRefresh: Date?
    }

    init(fileURL: URL = URL.applicationSupportDirectory.appending(path: "prices.json")) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL), let file = try? JSONDecoder().decode(File.self, from: data) {
            history = file.history
            tracked = file.tracked
            lastRefresh = file.lastRefresh
        }
    }

    func points(_ cardId: String) -> [PricePoint] { history[cardId] ?? [] }
    func isTracked(_ cardId: String) -> Bool { tracked.contains(cardId) }
    var isRefreshing: Bool { if case .refreshing = status { true } else { false } }

    func setTracked(_ cardId: String, _ on: Bool) {
        if on { tracked.insert(cardId) } else { tracked.remove(cardId) }
        save()
    }

    /// Change over `days` in the preferred feed, as a fraction; nil without two points.
    func change(_ cardId: String, days: Int, source: PriceSource) -> Double? {
        let pts = points(cardId)
        guard let last = pts.last, let now = last.value(source) else { return nil }
        let since = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        guard let base = pts.last(where: { $0.date <= since }) ?? pts.first, base.day != last.day,
              let then = base.value(source), then > 0 else { return nil }
        return (now - then) / then
    }

    /// A card's value in the display currency: its latest checked price, else the catalog's.
    func value(of card: Card, source: PriceSource) -> Double? {
        if let v = points(card.cardId).last?.value(source) { return v }
        return card.value(preferring: source).map { Money.shared.convert($0.amount, from: $0.currency) }
    }

    // MARK: Refreshing

    /// Whether the person's schedule says it's time: on open (throttled), or once the interval has passed.
    func isDue(_ schedule: PriceRefresh) -> Bool {
        guard let last = lastRefresh else { return true }
        return Date().timeIntervalSince(last) >= (schedule.interval ?? Self.openThrottle)
    }

    func refreshIfDue(_ schedule: PriceRefresh, cards: [String], catalog: CatalogStore) async {
        guard isDue(schedule) else { return }
        await refresh(cards: cards, catalog: catalog)
    }

    /// Fetches today's prices for `cards` plus everything tracked, records them and refreshes the catalog copy.
    func refresh(cards: [String], catalog: CatalogStore) async {
        if let running { await running.value; return }
        let task = Task { await runRefresh(ids: Array(Set(cards).union(tracked)), catalog: catalog) }
        running = task
        await task.value
        running = nil
    }

    private func runRefresh(ids: [String], catalog: CatalogStore) async {
        // Hand-added cards have no price anywhere.
        let ids = ids.filter { !HandAdded.contains($0) }
        guard !ids.isEmpty else {
            lastRefresh = Date()
            lastResult = String(localized: "Nothing to check yet: add cards to your collection or track a card's price.")
            save()
            return
        }
        let today = Self.dayFormatter.string(from: Date())
        // Anything TCGdex lists is priced there, per card; the rest by set from pokemontcg.io.
        let english = ids.filter { TCGdex.ref($0) == nil }
        let international = ids.filter { TCGdex.ref($0) != nil }
        var fresh: [String: JSONValue] = [:]
        status = .refreshing(done: 0, total: ids.count)

        // Each answer is recorded as it lands, so a run that's cut short still keeps what it got.
        func take(_ got: [String: JSONValue]) {
            for (id, p) in got { record(id, prices: p, day: today) }
            fresh.merge(got) { _, new in new }
            status = .refreshing(done: fresh.count, total: ids.count)
        }
        let result = await PokemonTCG.prices(english) { got in take(got) }
        // pokemontcg.io carries no prices for its newest sets; TCGdex has them.
        let unpriced = english.filter { fresh[$0].flatMap(PriceMath.headline) == nil }
        if !unpriced.isEmpty { take(await TCGdex.englishPrices(lookup(unpriced, catalog: catalog))) }
        save()
        await withTaskGroup(of: (String, JSONValue?).self) { group in
            var queue = international.makeIterator()
            func next() {
                guard let id = queue.next() else { return }
                group.addTask { (id, try? await TCGdex.prices(id)) }
            }
            for _ in 0..<4 { next() }
            while let (id, prices) = await group.next() {
                if let prices { take([id: prices]) }
                next()
            }
        }

        let missed = ids.count - fresh.count
        if fresh.isEmpty {
            status = .failed(String(localized: "Couldn't reach the price sources. Try again in a moment."))
            lastResult = nil
            return
        }
        lastRefresh = Date()
        save()
        let stillFailed = result.failed.filter { fresh[$0] == nil }.count
        status = stillFailed == 0 ? .idle : .failed(String(localized: "\(stillFailed) cards couldn't be checked this time; the next check tries them again."))
        lastResult = missed == 0
            ? String(localized: "Prices updated for \(fresh.count) cards.")
            : String(localized: "Prices updated for \(fresh.count) of \(ids.count) cards.")

        // The catalog shows the same fresh figures.
        var changed: [Card] = []
        for (id, card) in await catalog.cards(Array(fresh.keys)) {
            guard let prices = fresh[id], prices != card.prices, prices.object?.isEmpty == false else { continue }
            var c = card
            c.prices = prices
            c.marketValue = PriceMath.headline(prices)
            changed.append(c)
        }
        if !changed.isEmpty { await catalog.replace(changed) }
    }

    /// Checks one card now (at most hourly): opening a card or tracking it shows a real price.
    func checkToday(_ card: Card, catalog: CatalogStore) async {
        let today = Self.dayFormatter.string(from: Date())
        let id = card.cardId
        guard !HandAdded.contains(id) else { return }
        // Seeding from the catalog also writes today's point, so go by when the card was really fetched.
        guard !checking.contains(id), Date().timeIntervalSince(lastChecked[id] ?? .distantPast) > 3600 else { return }
        checking.insert(id)
        defer { checking.remove(id) }
        let fresh: JSONValue?
        if TCGdex.ref(id) != nil {
            fresh = try? await TCGdex.prices(id)
        } else {
            let got = await PokemonTCG.prices([id]).prices[id]
            fresh = got.flatMap(PriceMath.headline) != nil ? got : await TCGdex.englishPrices(lookup([id], catalog: catalog))[id] ?? got
        }
        // Swiped past before an answer: ask again next time.
        if Task.isCancelled, fresh == nil { return }
        lastChecked[id] = Date()
        guard let fresh, fresh.object?.isEmpty == false else { return }
        record(id, prices: fresh, day: today)
        save()
        if fresh != card.prices {
            var c = card
            c.prices = fresh
            c.marketValue = PriceMath.headline(fresh)
            await catalog.replace([c])
        }
    }

    /// Set name and collector number for each card, which is how TCGdex's English cards are matched.
    private func lookup(_ ids: [String], catalog: CatalogStore) -> [String: (set: String, number: String)] {
        var out: [String: (set: String, number: String)] = [:]
        for id in ids {
            guard let s = catalog.summary(id), let set = catalog.set(s.setId) else { continue }
            out[id] = (set.name, s.number)
        }
        return out
    }

    /// When each card was last fetched on its own, so flipping through cards doesn't re-ask.
    @ObservationIgnored private var lastChecked: [String: Date] = [:]

    /// Adds today's point; a card's first point brings estimated ones from Cardmarket's averages with it.
    func record(_ cardId: String, prices: JSONValue, day: String) {
        let cm = prices.object?["cardmarket"]?.object
        let trend = cm?["trendPrice"]?.double ?? cm?["averageSellPrice"]?.double
        let tcg = (prices.object?["tcgplayer"]?.object ?? [:]).values.compactMap { $0.object?["market"]?.double }.max()
        guard trend != nil || tcg != nil else { return }
        var pts = history[cardId] ?? []
        if pts.isEmpty, let cm {
            for (days, key) in [(30, "avg30"), (7, "avg7"), (1, "avg1")] {
                guard let v = cm[key]?.double, v > 0, let d = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { continue }
                pts.append(PricePoint(day: Self.dayFormatter.string(from: d), cardmarket: v, estimated: true))
            }
        }
        pts.removeAll { $0.day == day }
        pts.append(PricePoint(day: day, cardmarket: trend, tcgplayer: tcg))
        pts.sort { $0.day < $1.day }
        if pts.count > Self.keepDays { pts.removeFirst(pts.count - Self.keepDays) }
        history[cardId] = pts
    }

    /// Seeds history from what the catalog already knows, without a network request.
    func seed(from cards: [Card]) {
        let today = Self.dayFormatter.string(from: Date())
        var touched = false
        for c in cards where history[c.cardId] == nil {
            record(c.cardId, prices: c.prices, day: today)
            touched = touched || history[c.cardId] != nil
        }
        if touched { save() }
    }

    func clear() {
        history = [:]
        lastRefresh = nil
        save()
    }

    private func save() {
        let file = File(history: history, tracked: tracked, lastRefresh: lastRefresh)
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Background

    /// Asks iOS to wake Dex for prices after the interval; "on open" needs no background time.
    static func schedule(_ refresh: PriceRefresh) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
        guard let interval = refresh.interval else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        try? BGTaskScheduler.shared.submit(request)
    }
}
