// International sets from TCGdex. Ids are prefixed with the language ("ja:M2", "ja:M2-013"),
// the same scheme the iOS app uses, so cards added on a phone sync here.
const BASE = 'https://api.tcgdex.net/v2'
const MAX_RETRIES = 4
const PACE_MS = 150

export const LANGUAGES = ['ja', 'ko', 'zh-tw', 'zh-cn', 'th', 'id']

export default class TcgdexSource {
  id = 'tcgdex'
  label = 'TCGdex'

  async _get(path) {
    let lastErr
    for (let attempt = 0; attempt <= MAX_RETRIES; attempt++) {
      if (attempt) await sleep(1000 * 2 ** (attempt - 1))
      try {
        const res = await fetch(`${BASE}${path}`, { headers: { Accept: 'application/json', 'User-Agent': 'Nucleus-Dex/0.1' } })
        if (res.status === 429 || res.status >= 500) { lastErr = new Error(`upstream ${res.status}`); continue }
        if (!res.ok) throw new Error(`upstream ${res.status}`)
        return await res.json()
      } catch (err) {
        lastErr = err
      }
    }
    throw lastErr || new Error('request failed')
  }

  /** The language's sets, without details: [{ setId, total }]. */
  async listSets(lang) {
    const rows = await this._get(`/${lang}/sets`)
    return (Array.isArray(rows) ? rows : []).map((s) => ({
      setId: `${lang}:${s.id}`,
      bareId: s.id,
      total: num(s.cardCount?.total) ?? 0,
    }))
  }

  /** One set with its cards. TCGdex's set listing is slim: rarity and prices come per card, which the app fetches itself. */
  async fetchSet(lang, bareId) {
    await sleep(PACE_MS)
    const d = await this._get(`/${lang}/sets/${encodeURIComponent(bareId)}`)
    const setId = `${lang}:${d.id}`
    const cards = Array.isArray(d.cards) ? d.cards : []
    const set = {
      setId,
      name: d.name || d.id,
      seriesId: `${lang}:${d.serie?.id || 'other'}`,
      seriesName: d.serie?.name || '',
      printedTotal: num(d.cardCount?.official) ?? 0,
      total: cards.length || num(d.cardCount?.total) || 0,
      releaseDate: parseDate(d.releaseDate),
      ptcgoCode: d.id,
      symbolUrl: d.symbol ? `${d.symbol}.png` : null,
      logoUrl: d.logo ? `${d.logo}.png` : null,
      language: lang,
    }
    return {
      set,
      cards: cards.map((c) => ({
        cardId: `${lang}:${c.id}`,
        name: c.name || '',
        number: String(c.localId ?? ''),
        rarity: '',
        supertype: '',
        subtypes: [],
        types: [],
        artist: '',
        flavorText: '',
        nationalPokedexNumbers: [],
        language: lang,
        images: { small: c.image ? `${c.image}/low.webp` : null, large: c.image ? `${c.image}/high.webp` : null },
        marketValue: null,
        prices: {},
        links: {},
      })),
    }
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

function num(v) {
  const n = Number(v)
  return Number.isFinite(n) ? n : null
}

function parseDate(v) {
  if (!v) return null
  const d = new Date(String(v).replace(/\//g, '-'))
  return Number.isNaN(d.getTime()) ? null : d
}
