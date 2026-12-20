import Foundation

/// Turns text read off a card (collector number, printed total, set code, name) into catalog cards, best first.
@MainActor
struct CardMatcher {
    struct Match: Identifiable, Equatable {
        var card: CardSummary
        /// 0…1; above `confident` it's safe to show as "the" card.
        var score: Double
        var id: String { card.cardId }
    }

    static let confident = 0.75

    let catalog: CatalogStore

    /// What the text says, before looking anything up. Pure, so it's testable.
    struct Reading: Equatable {
        var number: String?
        var printedTotal: Int?
        var codes: [String] = []
        var lines: [String] = []
    }

    static func read(_ lines: [String]) -> Reading {
        var r = Reading()
        r.lines = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let text = r.lines.joined(separator: " ")
        // "025/198", "TG05/TG30", "SV045/SV122".
        if let m = text.firstMatch(of: /([A-Za-z]{0,3}\d{1,3}[A-Za-z]?)\s*\/\s*[A-Za-z]{0,3}(\d{1,3})/) {
            r.number = CatalogStore.trimNumber(String(m.1))
            r.printedTotal = Int(m.2)
        } else if let m = text.firstMatch(of: /\b(MEP|SWSH|SVP|SM|XY|BW|HGSS|DP|SV)\s?(?:EN\s?)?(\d{1,3})\b/) {
            // Black star promos print a code and number with no total.
            r.codes.append(String(m.1).lowercased())
            r.number = CatalogStore.trimNumber(String(m.2))
        }
        // Short uppercase tokens near the number are usually the set code ("SVI", "PAL", "MEW").
        for token in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where (2...5).contains(token.count) {
            let t = String(token)
            if t == t.uppercased(), t.contains(where: \.isLetter), !["HP", "EX", "GX", "VMAX", "VSTAR", "EN", "LV", "TM", "ITEM"].contains(t) {
                r.codes.append(t.lowercased())
            }
        }
        return r
    }

    /// `thorough` also tries partial and non-Latin names, which walks the whole catalog: for stills, not live frames.
    func match(_ lines: [String], thorough: Bool = true) -> [Match] {
        let r = Self.read(lines)
        // Japanese, Korean and Chinese lines also count under the Pokémon's English name.
        let names = r.lines.flatMap { line in [Normalize.name(line)] + SpeciesNames.english(in: line).map(Normalize.name) }.filter { $0.count >= 3 }
        var scored: [String: Match] = [:]

        func nameScore(_ s: CardSummary) -> Double {
            guard !s.searchName.isEmpty else { return 0 }
            if names.contains(s.searchName) { return 1 }
            if names.contains(where: { $0.contains(s.searchName) || (s.searchName.contains($0) && $0.count >= 5) }) { return 0.8 }
            // Non-Latin names don't survive `Normalize.name`; compare raw text for them.
            if r.lines.contains(where: { $0.contains(s.name) && s.name.count >= 2 }) { return 0.9 }
            return 0
        }

        let index = catalog.scanLookup
        if let number = r.number {
            for s in index.byNumber[number] ?? [] {
                let set = catalog.set(s.setId)
                var score = 0.35
                if let total = r.printedTotal {
                    guard set?.printedTotal == total || set?.total == total else { continue }
                    score += 0.25
                }
                if let set, r.codes.contains(set.code.lowercased()) || r.codes.contains(CatalogLanguage.bare(set.setId).lowercased()) { score += 0.2 }
                score += nameScore(s) * 0.4
                scored[s.cardId] = Match(card: s, score: min(1, score))
            }
        }
        // No number read: fall back to the name, which can be many printings.
        if scored.isEmpty, !names.isEmpty, !thorough {
            for name in names { for s in index.byName[name] ?? [] { scored[s.cardId] = Match(card: s, score: 0.5) } }
        } else if scored.isEmpty, !names.isEmpty {
            for s in catalog.summaries {
                let n = nameScore(s)
                if n >= 0.8 { scored[s.cardId] = Match(card: s, score: n * 0.5) }
            }
        }
        // Among equals, newer sets first: that's what people are opening.
        return scored.values.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return (catalog.set($0.card.setId)?.releaseDate ?? "") > (catalog.set($1.card.setId)?.releaseDate ?? "")
        }
        .prefix(12).map { $0 }
    }
}
