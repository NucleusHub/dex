# Dex for iOS

A native SwiftUI port of the Dex Pokémon TCG collection tracker. It works local-first, the same way Watchlist does: the collection, binders and the whole card catalog live on the device, so the app works offline, without an account, and while the server is down.

## Build

```sh
brew install xcodegen
xcodegen generate        # writes Dex.xcodeproj from project.yml
open Dex.xcodeproj
```

The app needs iOS 17 and uses [NucleusUI](https://github.com/NucleusHub/nucleus-native-ui) through Swift Package Manager.

Debug launch arguments (Scheme → Run → Arguments): `-sampleData -skipWelcome`. Add `-resetAll` for a clean start, `-tab dex|collection|binders|stats` to open a tab, and `-route settings|catalog|search|series|set|card|binder|newbinder|signin` to open a screen.

## Where data comes from

| What | Source | Notes |
|---|---|---|
| Collection, binders, settings | On the device, synced with `/api/dex` | Pending changes and tombstones go up when the server is reachable; if both sides changed, the later edit wins; the first sync never deletes on the server. |
| English catalog | The Dex server, plus pokemontcg.io for sets the server doesn't have yet, plus TCGdex for sets pokemontcg.io lacks (MEP promos, trainer kits, McDonald's…) | Without an account, everything comes from pokemontcg.io and TCGdex. TCGdex-only sets are prefixed `en:` and stay on the device; TCG Pocket sets are left out. Updates fetch only changed sets. |
| Japanese, Korean, Chinese, Thai, Indonesian | The server when an admin enabled the language, otherwise TCGdex (Settings → Card catalog) | Card ids are prefixed (`ja:M2-013`). Cards from sets the server has sync; the rest stay on the device. Names also search in English through `SpeciesNames.json` (`design/species.py`, from PokeAPI). |
| Prices and charts | pokemontcg.io (EN) and TCGdex (others, `en:` sets, and English sets pokemontcg.io has no price for), straight from the phone | One point per day in `prices.json`. The first point is seeded from Cardmarket's 30/7/1-day averages and drawn dashed. |
| Card pictures | Cached on disk as you view them | Settings can save the whole collection's pictures ahead of time. |

The refresh schedule is set in Settings → Prices: on every open (the default, throttled to once per 10 minutes), or every 1, 6, 12 or 24 hours. Intervals also run as a `BGAppRefreshTask` (`com.nucleushome.dex.prices`) when iOS allows it.

## Search and scanning

Search understands names (Latin and non-Latin), collector numbers, `N/T` (`4/102`), and a set code with a number (`PRE 124`, `SVI 25/198`, `M2 013`). It ignores case and leading zeros.

The scanner (the middle button in the bottom bar) uses VisionKit live text, or Vision on a picked photo. It reads the number, total, set code and name, then matches them against the catalog on the device. Turn on auto-add and a confident match is added once it has held steady for a moment.

## Translations

`python3 design/cs.py` writes `Dex/Resources/Localizable.xcstrings`, with Czech and English plurals. When you add a string in Swift, add its Czech version to `CS` in that script.

## Tests

```sh
xcodebuild test -scheme Dex -destination 'platform=iOS Simulator,name=iPhone 15 Pro'
TEST_RUNNER_DEX_LIVE=1 xcodebuild test …   # also hits pokemontcg.io and TCGdex
TEST_RUNNER_DEX_PHONE_CATALOG=/path/to/catalog xcodebuild test … -only-testing:DexTests/PhoneCatalogTests   # a real update on a copy of a phone's catalog folder
```

`DexUITests` checks that pages only scroll vertically, that a swipe right goes back without opening the row under the finger, and that binder pages still turn. `ScreenshotTests` saves every screen, in English and Czech, to `TEST_RUNNER_SHOT_DIR` if set. Only-unit run: `-only-testing:DexTests`.

## Server setup this app needs

The server changes are on the `server-ios` branch of this repo, checked out at `../../worktrees/dex-server`:
- `nucleusId.clientId: dex` in `nucleus.app.json`. Register the client once: `docker compose exec api npm run client -- create dex "Dex" com.nucleushome.dex:/oauth`.
- Cover uploads go to `POST /api/dex/upload` (signed in) and are served from `/api/dex/uploads/…`. Both sit under the route the app already has.
- New sets are fetched automatically once a day, after an admin has filled the catalog once.
- An admin can switch on TCGdex languages in the web app's settings (Catalog tab). The server stores those sets with the same ids as the phone, so international cards sync like English ones.
