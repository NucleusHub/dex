import mongoose from 'mongoose'

/** What a profile's collection was worth on one day, per currency. */
const valuePointSchema = new mongoose.Schema({
  profileId: { type: mongoose.Schema.Types.ObjectId, ref: 'Profile', required: true },
  day: { type: String, required: true },
  totals: { type: [{ _id: false, currency: String, amount: Number, cards: Number }], default: [] },
})

valuePointSchema.index({ profileId: 1, day: 1 }, { unique: true })

export default mongoose.model('DexValuePoint', valuePointSchema)
