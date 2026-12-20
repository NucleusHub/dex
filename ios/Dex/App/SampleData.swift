import Foundation

/// A tiny catalog and collection for `-sampleData`: screenshots and UI work without a server.
enum SampleData {
    static let series: [Series] = [
        Series(seriesId: "base", name: "Base", setCount: 1, cardCount: 6, firstRelease: "1999-01-09", lastRelease: "1999-01-09"),
    ]

    static let sets: [CardSet] = [
        CardSet(setId: "base1", name: "Base", seriesId: "base", seriesName: "Base", printedTotal: 102, total: 6, releaseDate: "1999-01-09",
                ptcgoCode: "BS", symbolUrl: "https://images.pokemontcg.io/base1/symbol.png", logoUrl: "https://images.pokemontcg.io/base1/logo.png"),
    ]

    static let cards: [Card] = [
        ("4", "Charizard", "Rare Holo", ["Fire"], 380.0),
        ("2", "Blastoise", "Rare Holo", ["Water"], 120.0),
        ("15", "Venusaur", "Rare Holo", ["Grass"], 95.0),
        ("58", "Pikachu", "Common", ["Lightning"], 4.5),
        ("44", "Bulbasaur", "Common", ["Grass"], 1.2),
        ("63", "Squirtle", "Common", ["Water"], 1.8),
    ].map { number, name, rarity, types, price in
        Card(cardId: "base1-\(number)", name: name, setId: "base1", setName: "Base", seriesId: "base", seriesName: "Base", number: number,
             rarity: rarity, types: types, artist: "Mitsuhiro Arita",
             images: .init(small: "https://images.pokemontcg.io/base1/\(number).png", large: "https://images.pokemontcg.io/base1/\(number)_hires.png"),
             marketValue: MarketValue(amount: price, currency: "EUR", source: "cardmarket"),
             prices: ["cardmarket": ["trendPrice": .number(price), "lowPrice": .number(price * 0.7)]])
    }

    static var document: DexDocument {
        let now = Timestamp.now()
        var doc = DexDocument()
        for (id, q) in [("base1-4", 1), ("base1-58", 3), ("base1-44", 1)] {
            doc.items[id] = CollectionItem(cardId: id, setId: "base1", seriesId: "base", quantity: q, favorite: id == "base1-4", addedAt: now, updatedAt: now)
        }
        doc.binders = [Binder(id: RecordID.make(), name: "Kanto starters", layout: .threeByThree, pageCount: 2,
                              cover: BinderCover(kind: .card, refId: "base1-4"),
                              slots: [BinderSlot(position: 0, cardId: "base1-44"), BinderSlot(position: 1, cardId: "base1-4"), BinderSlot(position: 2, cardId: "base1-63")],
                              createdAt: now, updatedAt: now)]
        return doc
    }
}
