import { Router } from 'express'
import { upload, PUBLIC_PREFIX } from '../utils/uploads.js'

const router = Router()

router.post('/upload', (req, res) => {
  upload.single('image')(req, res, (err) => {
    if (err) return res.status(400).json({ error: err.message })
    if (!req.file) return res.status(400).json({ error: 'No file uploaded' })
    res.json({ url: `${PUBLIC_PREFIX}${req.file.filename}` })
  })
})

export default router
