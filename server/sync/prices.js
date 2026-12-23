import Card from '../models/Card.js'
import CollectionItem from '../models/CollectionItem.js'
import CatalogState from '../models/CatalogState.js'
import { getSourceById, DEFAULT_SOURCE_ID } from '../sources/index.js'
import { loadConfig } from './runner.js'
import { recordValues, today } from '../utils/value.js'

let running = false
// Just under the hourly check, so a failed refresh is retried by the next one.
const LEASE_MS = 50 * 60 * 1000

// Both copies of the server run this during a deploy; the lease lets one of them through.
async function claimPrices(now = new Date()) {
  const claimed = await CatalogState.updateOne(
    { key: 'catalog', pricesDay: { $ne: today() }, $or: [{ pricesClaimedAt: null }, { pricesClaimedAt: { $lt: new Date(now - LEASE_MS) } }] },
    { $set: { pricesClaimedAt: now } },
  )
  return claimed.modifiedCount > 0
}

/** Once a day: fresh prices for the sets people own cards from, then each collection's value.
 *  The catalog sync skips sets it already has, so it never updates their prices. */
export async function refreshPrices() {
  const config = await loadConfig()
  if (running || config.pricesDay === today()) return
  running = true
  try {
    if (!(await claimPrices())) return
    const source = getSourceById(config.sourceId) || getSourceById(DEFAULT_SOURCE_ID)
    // "ja:…" and "en:…" sets come from TCGdex, whose set listing has no prices.
    const setIds = await CollectionItem.distinct('setId', { setId: { $not: /:/ } })
    let failed = 0
    for (const setId of setIds) {
      try {
        const priced = (await source.fetchCards(setId, config)).filter((c) => c.marketValue)
        if (!priced.length) continue
        await Card.bulkWrite(
          priced.map((c) => ({
            updateOne: { filter: { cardId: c.cardId }, update: { $set: { marketValue: c.marketValue, prices: c.prices, links: c.links } } },
          })),
          { ordered: false }
        )
      } catch (err) {
        failed++
        console.warn(`[dex] prices for set "${setId}" failed (${err.message})`)
      }
    }
    // Nothing came through, so the source is down: leave the day open for the next hourly check.
    if (setIds.length && failed === setIds.length) return
    await recordValues()
    await CatalogState.updateOne({ key: 'catalog' }, { $set: { pricesDay: today() } })
    console.log(`[dex] prices refreshed for ${setIds.length - failed} of ${setIds.length} sets`)
  } finally {
    running = false
  }
}

export function scheduleDailyPrices() {
  const check = () => refreshPrices().catch((err) => console.warn('[dex] price refresh failed:', err.message))
  setTimeout(check, 2 * 60 * 1000)
  setInterval(check, 60 * 60 * 1000).unref()
}
