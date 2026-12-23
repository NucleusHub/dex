import Series from '../models/Series.js'
import Set_ from '../models/Set.js'
import Card from '../models/Card.js'
import CatalogState from '../models/CatalogState.js'
import { getSourceById, DEFAULT_SOURCE_ID } from '../sources/index.js'
import TcgdexSource, { LANGUAGES, isPocket } from '../sources/TcgdexSource.js'
import { normalizeName, numberSortKey, seriesSlug } from '../utils/normalize.js'
import { syncRunning } from './state.js'

let inFlight = false

export function isRunning() {
  return inFlight
}

async function patchState(patch) {
  await CatalogState.findOneAndUpdate({ key: 'catalog' }, { $set: patch }, { upsert: true })
}

export async function loadConfig() {
  const doc = await CatalogState.findOneAndUpdate(
    { key: 'catalog' },
    { $setOnInsert: { sourceId: DEFAULT_SOURCE_ID } },
    // Reading must not bump updatedAt, which tells a live sync from a dead one.
    { upsert: true, new: true, timestamps: false }
  ).select('+apiKey').lean()
  return doc
}

export async function runSync({ force = false } = {}) {
  if (inFlight) return { started: false, reason: 'already-running' }
  inFlight = true

  try {
    const config = await loadConfig()
    const source = getSourceById(config.sourceId) || getSourceById(DEFAULT_SOURCE_ID)
    if (!source) throw new Error(`unknown card source "${config.sourceId}"`)
    if (!source.available(config)) throw new Error(`source "${source.id}" is not configured`)

    await patchState({
      status: 'running', phase: 'sets', error: '',
      processed: 0, total: 0, cardsWritten: 0,
      startedAt: new Date(), finishedAt: null,
    })

    const sets = await source.fetchSets(config)
    if (!sets.length) throw new Error('source returned no sets')

    await Set_.bulkWrite(
      sets.map((s) => ({
        updateOne: {
          filter: { setId: s.setId },
          update: {
            $set: {
              name: s.name,
              seriesId: seriesSlug(s.seriesName),
              seriesName: s.seriesName,
              printedTotal: s.printedTotal,
              total: s.total,
              releaseDate: s.releaseDate,
              ptcgoCode: s.ptcgoCode,
              symbolUrl: s.symbolUrl,
              logoUrl: s.logoUrl,
              legalities: s.legalities,
              source: source.id,
            },
          },
          upsert: true,
        },
      })),
      { ordered: false }
    )

    const ordered = [...sets].sort((a, b) => (a.releaseDate?.getTime() ?? 0) - (b.releaseDate?.getTime() ?? 0))

    const resumeAt = force ? '' : (config.cursorSetId || '')
    let skipping = !!resumeAt && ordered.some((s) => s.setId === resumeAt)

    const localCounts = new Map(
      (await Card.aggregate([{ $group: { _id: '$setId', n: { $sum: 1 } } }])).map((r) => [r._id, r.n])
    )

    await patchState({ phase: 'cards', total: ordered.length, processed: 0 })

    let processed = 0
    let cardsWritten = 0
    const failedSets = []
    let consecutiveFailures = 0
    const MAX_CONSECUTIVE_FAILURES = 8
    let abortedEarly = false

    for (const set of ordered) {
      processed++

      if (skipping) {
        if (set.setId === resumeAt) skipping = false
        await patchState({ processed })
        continue
      }

      const have = localCounts.get(set.setId) ?? 0
      if (!force && set.total > 0 && have >= set.total) {
        await patchState({ processed, cursorSetId: set.setId })
        continue
      }

      let cards
      try {
        cards = await source.fetchCards(set.setId, config)
      } catch (err) {
        failedSets.push(set.setId)
        consecutiveFailures++
        console.warn(`[dex] set "${set.setId}" failed (${err.message}) — skipping, will retry next run`)
        await patchState({ processed, cardsWritten })
        if (consecutiveFailures >= MAX_CONSECUTIVE_FAILURES) {
          console.error(`[dex] ${MAX_CONSECUTIVE_FAILURES} sets failed in a row — stopping; upstream looks unavailable`)
          abortedEarly = true
          break
        }
        continue
      }
      consecutiveFailures = 0

      if (cards.length) {
        const seriesId = seriesSlug(set.seriesName)
        await Card.bulkWrite(
          cards.map((c) => ({
            updateOne: {
              filter: { cardId: c.cardId },
              update: {
                $set: {
                  name: c.name,
                  searchName: normalizeName(c.name),
                  setId: set.setId,
                  setName: set.name,
                  seriesId,
                  seriesName: set.seriesName,
                  number: c.number,
                  numberSort: numberSortKey(c.number),
                  rarity: c.rarity,
                  supertype: c.supertype,
                  subtypes: c.subtypes,
                  types: c.types,
                  artist: c.artist,
                  flavorText: c.flavorText,
                  nationalPokedexNumbers: c.nationalPokedexNumbers,
                  language: c.language,
                  images: c.images,
                  marketValue: c.marketValue || {},
                  prices: c.prices,
                  links: c.links,
                  source: source.id,
                },
              },
              upsert: true,
            },
          })),
          { ordered: false }
        )
        cardsWritten += cards.length
      }

      await patchState({ processed, cardsWritten, cursorSetId: set.setId })
    }

    await patchState({ phase: 'english' })
    const gaps = await syncEnglishGaps({ force, localCounts })
    cardsWritten += gaps.cardsWritten
    failedSets.push(...gaps.failed)
    await patchState({ cardsWritten })

    const languages = (config.languages || []).filter((l) => LANGUAGES.includes(l))
    if (languages.length) {
      await patchState({ phase: 'languages' })
      const intl = await syncLanguages(languages, { force, localCounts })
      cardsWritten += intl.cardsWritten
      failedSets.push(...intl.failed)
      await patchState({ cardsWritten })
    }

    await patchState({ phase: 'series' })
    await rebuildSeries()

    const [seriesCount, setCount, cardCount] = await Promise.all([
      Series.estimatedDocumentCount(),
      Set_.estimatedDocumentCount(),
      Card.estimatedDocumentCount(),
    ])

    const counts = { series: seriesCount, sets: setCount, cards: cardCount }
    const partial = failedSets.length > 0

    await patchState({
      status: partial ? 'error' : 'idle',
      phase: '',
      error: partial
        ? `${failedSets.length} of ${ordered.length} sets could not be fetched${abortedEarly ? ' (stopped early — upstream unavailable)' : ''}. Run the sync again to retry just those.`
        : '',
      finishedAt: new Date(),
      ...(partial ? {} : { lastSyncAt: new Date() }),
      cursorSetId: '',
      counts,
    })

    return { started: true, sets: ordered.length, cards: cardsWritten, failed: failedSets }
  } catch (err) {
    console.error('[dex] catalog sync failed:', err)
    await patchState({ status: 'error', error: String(err.message || err), finishedAt: new Date() })
    return { started: true, error: String(err.message || err) }
  } finally {
    inFlight = false
  }
}

const tcgdex = new TcgdexSource()

/** English sets the main source lacks (MEP promos, trainer kits, McDonald's…), from TCGdex as "en:<id>", the phone's ids.
 *  A set the main source has under the same id or name is skipped, so nothing shows twice. */
async function syncEnglishGaps({ force, localCounts }) {
  let briefs
  try {
    briefs = await tcgdex.listSets('en')
  } catch (err) {
    console.warn(`[dex] TCGdex en unavailable (${err.message})`)
    return { cardsWritten: 0, failed: ['en:*'] }
  }
  // Sets stored before the language field existed have none; they're English too.
  const english = await Set_.find({ language: { $in: ['en', null] }, setId: { $not: /^en:/ } }).select('setId name seriesId seriesName').lean()
  const ids = new Set(english.map((s) => s.setId))
  const names = new Set(english.map((s) => normalizeName(s.name)))
  const seriesByName = new Map(english.map((s) => [normalizeName(s.seriesName), { seriesId: s.seriesId, seriesName: s.seriesName }]))
  const gaps = briefs.filter((b) => !isPocket(b.bareId) && !ids.has(b.bareId) && !names.has(normalizeName(b.name)))
  return writeTcgdexSets('en', gaps, { force, localCounts, seriesByName })
}

/** Each enabled language from TCGdex; sets already complete here are skipped unless forced. */
async function syncLanguages(languages, { force, localCounts }) {
  let cardsWritten = 0
  const failed = []
  for (const lang of languages) {
    let briefs
    try {
      briefs = await tcgdex.listSets(lang)
    } catch (err) {
      console.warn(`[dex] TCGdex ${lang} unavailable (${err.message})`)
      failed.push(`${lang}:*`)
      continue
    }
    const done = await writeTcgdexSets(lang, briefs, { force, localCounts })
    cardsWritten += done.cardsWritten
    failed.push(...done.failed)
  }
  return { cardsWritten, failed }
}

async function writeTcgdexSets(lang, briefs, { force, localCounts, seriesByName }) {
  let cardsWritten = 0
  const failed = []
  // TCGdex's count can exceed the cards it actually lists; compare with what the last fetch stored.
  const stored = new Map((await Set_.find({ setId: { $in: briefs.map((b) => b.setId) } }).select('setId total').lean()).map((s) => [s.setId, s.total]))
  for (const brief of briefs) {
    await patchState({ status: 'running' })
    const have = localCounts.get(brief.setId) ?? 0
    if (!force && have > 0 && have >= (stored.get(brief.setId) ?? brief.total)) continue
    try {
      const { set, cards } = await tcgdex.fetchSet(lang, brief.bareId, seriesByName)
      // Many sets are listed without cards yet; leave them out until they have some.
      if (!set || !cards.length) continue
      await Set_.updateOne({ setId: set.setId }, { $set: { ...set, legalities: {}, source: tcgdex.id } }, { upsert: true })
      {
        await Card.bulkWrite(
          cards.map((c) => ({
            updateOne: {
              filter: { cardId: c.cardId },
              // Prices and details the phone filled in aren't known here; keep any already stored.
              update: {
                $set: {
                  name: c.name, searchName: normalizeName(c.name), setId: set.setId, setName: set.name,
                  seriesId: set.seriesId, seriesName: set.seriesName, number: c.number, numberSort: numberSortKey(c.number),
                  language: lang, images: c.images, source: tcgdex.id,
                },
                $setOnInsert: { rarity: '', supertype: '', subtypes: [], types: [], artist: '', flavorText: '', nationalPokedexNumbers: [], marketValue: {}, prices: {}, links: {} },
              },
              upsert: true,
            },
          })),
          { ordered: false }
        )
        cardsWritten += cards.length
      }
    } catch (err) {
      console.warn(`[dex] TCGdex set ${brief.setId} failed (${err.message})`)
      failed.push(brief.setId)
    }
  }
  return { cardsWritten, failed }
}

/** Fetches only what's new once a day, so new releases appear without an admin running the sync. */
export function scheduleDailySync() {
  const DAY = 24 * 60 * 60 * 1000
  const check = async () => {
    try {
      const state = await loadConfig()
      if (inFlight || syncRunning(state)) return
      // Only top up a catalog an admin has filled once; the first full download stays a deliberate step.
      if ((state.counts?.cards ?? 0) === 0) return
      const last = state.finishedAt ? new Date(state.finishedAt).getTime() : 0
      if (Date.now() - last < DAY) return
      console.log('[dex] daily catalog top-up')
      await runSync({ force: false })
    } catch (err) {
      console.warn('[dex] daily sync check failed:', err.message)
    }
  }
  setTimeout(check, 60 * 1000)
  setInterval(check, 60 * 60 * 1000).unref()
}

export async function rebuildSeries() {
  const grouped = await Set_.aggregate([
    { $sort: { releaseDate: -1 } },
    {
      $group: {
        _id: '$seriesId',
        name: { $first: '$seriesName' },
        language: { $first: '$language' },
        setCount: { $sum: 1 },
        cardCount: { $sum: '$total' },
        firstRelease: { $min: '$releaseDate' },
        lastRelease: { $max: '$releaseDate' },
        logos: { $push: '$logoUrl' },
      },
    },
  ])

  if (!grouped.length) return

  await Series.bulkWrite(
    grouped.map((g) => ({
      updateOne: {
        filter: { seriesId: g._id },
        update: {
          $set: {
            name: g.name || g._id,
            language: g.language || 'en',
            artworkPool: g.logos.filter(Boolean),
            setCount: g.setCount,
            cardCount: g.cardCount,
            firstRelease: g.firstRelease,
            lastRelease: g.lastRelease,
          },
          $setOnInsert: { artworkUrl: null },
        },
        upsert: true,
      },
    })),
    { ordered: false }
  )
}
