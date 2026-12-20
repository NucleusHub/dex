import path from 'path'
import fs from 'node:fs'
import multer from 'multer'
import { fileURLToPath } from 'url'

export const uploadsDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../uploads')

// Served under /api/dex so the app's one nginx route covers them; /uploads/ is the old form still stored on some binders.
export const PUBLIC_PREFIX = '/api/dex/uploads/'
const LEGACY_PREFIX = '/uploads/'

export function isUploadUrl(url) {
  return typeof url === 'string' && (url.startsWith(PUBLIC_PREFIX) || url.startsWith(LEGACY_PREFIX))
}

export function publicUrl(url) {
  return typeof url === 'string' && url.startsWith(LEGACY_PREFIX) ? PUBLIC_PREFIX + url.slice(LEGACY_PREFIX.length) : url
}

export function unlinkUpload(url) {
  if (isUploadUrl(url)) fs.unlink(path.join(uploadsDir, path.basename(url)), () => {})
}

export const upload = multer({
  storage: multer.diskStorage({
    destination: uploadsDir,
    filename: (_req, file, cb) => {
      const ext = path.extname(file.originalname).toLowerCase().replace(/[^.a-z0-9]/g, '')
      cb(null, `${Date.now()}-${Math.random().toString(36).slice(2)}${ext}`)
    },
  }),
  limits: { fileSize: 5 * 1024 * 1024 },
  fileFilter: (_req, file, cb) => {
    if (file.mimetype.startsWith('image/')) cb(null, true)
    else cb(new Error('Only image files are allowed'))
  },
})
