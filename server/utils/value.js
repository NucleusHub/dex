import CollectionItem from '../models/CollectionItem.js'
import ValuePoint from '../models/ValuePoint.js'
import { toObjectId } from './ids.js'

export const today = () => new Date().toISOString().slice(0, 10)

/** The collection's value now, one total per currency; cards without a price are left out. */
export async function collectionValue(profileId) {
  const pid = toObjectId(profileId)
  if (!pid) return []
  const rows = await CollectionItem.aggregate([
    { $match: { profileId: pid } },
    {
      $lookup: {
        from: 'dexcards',
        localField: 'cardId',
        foreignField: 'cardId',
        as: 'card',
        pipeline: [{ $project: { marketValue: 1 } }],
      },
    },
    { $unwind: '$card' },
    { $match: { 'card.marketValue.amount': { $ne: null } } },
    {
      $group: {
        _id: '$card.marketValue.currency',
        amount: { $sum: { $multiply: ['$card.marketValue.amount', '$quantity'] } },
        cards: { $sum: '$quantity' },
      },
    },
    { $sort: { cards: -1 } },
  ])
  return rows.map((r) => ({ currency: r._id || 'EUR', amount: r.amount, cards: r.cards }))
}

/** Stores today's value for everyone who has cards. */
export async function recordValues() {
  for (const profileId of await CollectionItem.distinct('profileId')) {
    const totals = await collectionValue(profileId)
    if (totals.length) await ValuePoint.updateOne({ profileId, day: today() }, { $set: { totals } }, { upsert: true })
  }
}
