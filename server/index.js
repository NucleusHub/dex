import 'dotenv/config'
import express from 'express'
import cors from 'cors'
import cookieParser from 'cookie-parser'
import mongoose from 'mongoose'
import dexRoutes from './routes/index.js'
import { loadBinderAccess } from './pluginHost.js'
import { uploadsDir } from './utils/uploads.js'
import { scheduleDailySync } from './sync/runner.js'
import { scheduleDailyPrices } from './sync/prices.js'
import { requireAppEnabled } from './core/server/appAccess.js'

const app = express()
const PORT = process.env.PORT || 3013

app.use(cors({ origin: true, credentials: true }))
app.use(express.json())
app.use(cookieParser())
// Cover pictures: random file names, readable without a session so <img> and the app's image cache load them.
app.use('/api/dex/uploads', express.static(uploadsDir))
app.use('/uploads', express.static(uploadsDir))

app.get('/api/dex/health', (_, res) => res.json({ ok: true }))
app.use('/api/dex', requireAppEnabled('dex'))
app.use('/api/dex', dexRoutes)

mongoose
  .connect(process.env.MONGODB_URI)
  .then(async () => {
    console.log('[dex] connected to MongoDB')
    await loadBinderAccess()
    app.listen(PORT, () => console.log(`[dex] server on port ${PORT}`))
    scheduleDailySync()
    scheduleDailyPrices()
  })
  .catch((err) => {
    console.error('[dex] MongoDB connection error:', err)
    process.exit(1)
  })
