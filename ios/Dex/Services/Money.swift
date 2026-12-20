import Foundation
import Observation

/// Shows every price in one currency. Cardmarket quotes EUR and TCGplayer USD; both are converted with ECB rates
/// (frankfurter.dev), refreshed daily and cached so conversion works offline.
@MainActor
@Observable
final class Money {
    static let shared = Money()

    static let currencies = ["EUR", "USD", "CZK", "GBP", "PLN", "CHF", "JPY"]

    /// The currency everything is shown in.
    var display: String { didSet { defaults.set(display, forKey: "displayCurrency") } }
    /// Units of each currency per 1 EUR.
    private(set) var rates: [String: Double]
    private(set) var ratesDate: String?

    @ObservationIgnored private let defaults = UserDefaults.standard

    /// Close enough for a first launch with no network; replaced by the day's ECB rates as soon as they load.
    private static let fallback: [String: Double] = ["EUR": 1, "USD": 1.07, "CZK": 24.5, "GBP": 0.84, "PLN": 4.44, "CHF": 0.93, "JPY": 173]

    private init() {
        let region = Locale.current.currency?.identifier ?? "EUR"
        display = defaults.string(forKey: "displayCurrency") ?? (Self.currencies.contains(region) ? region : "EUR")
        rates = (defaults.dictionary(forKey: "fxRates") as? [String: Double]) ?? Self.fallback
        ratesDate = defaults.string(forKey: "fxDate")
    }

    func convert(_ amount: Double, from: String, to: String? = nil) -> Double {
        let target = to ?? display
        guard from != target, let f = rates[from], let t = rates[target], f > 0 else { return amount }
        return amount / f * t
    }

    /// Fetches today's rates once a day.
    func refreshRates() async {
        if let fetched = defaults.object(forKey: "fxFetchedAt") as? Date, Date().timeIntervalSince(fetched) < 20 * 3600 { return }
        struct Reply: Decodable { var date: String; var rates: [String: Double] }
        var c = URLComponents(string: "https://api.frankfurter.dev/v1/latest")!
        c.queryItems = [URLQueryItem(name: "base", value: "EUR"), URLQueryItem(name: "symbols", value: Self.currencies.filter { $0 != "EUR" }.joined(separator: ","))]
        guard let data = try? await Upstream.get(c.url!, retries: 2), let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return }
        var r = reply.rates
        r["EUR"] = 1
        rates = r
        ratesDate = reply.date
        defaults.set(r, forKey: "fxRates")
        defaults.set(reply.date, forKey: "fxDate")
        defaults.set(Date(), forKey: "fxFetchedAt")
    }
}
