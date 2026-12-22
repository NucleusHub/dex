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

// The extension decides how the file is served, so it comes from this list and never from the uploaded name.
const EXTENSIONS = {
  'image/jpeg': '.jpg', 'image/png': '.png', 'image/webp': '.webp', 'image/gif': '.gif', 'image/avif': '.avif', 'image/heic': '.heic', 'image/heif': '.heif',
}

export const upload = multer({
  storage: multer.diskStorage({
    destination: uploadsDir,
    filename: (_req, file, cb) => {
      cb(null, `${Date.now()}-${Math.random().toString(36).slice(2)}${EXTENSIONS[file.mimetype]}`)
    },
  }),
  limits: { fileSize: 5 * 1024 * 1024 },
  fileFilter: (_req, file, cb) => {
    if (EXTENSIONS[file.mimetype]) cb(null, true)
    else cb(new Error('Only image files are allowed'))
  },
})
