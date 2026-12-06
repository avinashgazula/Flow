import { createHash } from 'node:crypto'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import type { Plugin } from 'vite'
import { faceFor, faceRules, type LicensedFace } from '../src/lib/licensedFaces.ts'

/* Berkeley Mono is a commercial face: its web licence lets the site serve it, but its files can't be in this public
   repository. They sit in fonts-licensed/berkeley-mono/ (git-ignored), put there by hand on a developer's machine or by
   CI, which decrypts them from fonts-licensed/berkeley-mono.tar.enc with a secret passphrase (scripts/licensed-fonts.sh). When they are there, the
   build ships them with hashed names and writes their @font-face rules into the page; when they aren't (a fork, a fresh
   clone), nothing is written and --font-mono falls through to the next face in its stack, so nothing is fetched that
   isn't there. A device with the face installed uses its own copy either way (local()). */

const folder = 'fonts-licensed/berkeley-mono'

export function licensedFonts(root: string): Plugin {
  const dir = join(root, folder)
  const faces = existsSync(dir) ? readdirSync(dir).map(faceFor).filter((f): f is LicensedFace => !!f).sort((a, b) => a.file.localeCompare(b.file)) : []
  // Named by their content, like Vite's own assets, so they can be cached for good.
  const builtName = (f: LicensedFace) => {
    const hash = createHash('sha256').update(readFileSync(join(dir, f.file))).digest('base64url').slice(0, 8)
    return `assets/${f.file.replace(/\.woff2$/i, '')}-${hash}.woff2`
  }
  let base = '/'
  let serving = false
  return {
    name: 'flow-licensed-fonts',
    configResolved: (config) => {
      base = config.base
      serving = config.command === 'serve'
    },
    buildStart() {
      if (serving) return
      for (const face of faces) this.emitFile({ type: 'asset', fileName: builtName(face), source: readFileSync(join(dir, face.file)) })
    },
    configureServer(server) {
      server.middlewares.use(`/${folder}/`, (req, res, next) => {
        const file = decodeURIComponent((req.url ?? '').replace(/^\//, '').split('?')[0]!)
        if (!faces.some((f) => f.file === file)) return next()
        res.setHeader('Content-Type', 'font/woff2')
        res.end(readFileSync(join(dir, file)))
      })
    },
    transformIndexHtml: {
      order: 'post',
      handler() {
        if (!faces.length) return []
        const href = (f: LicensedFace) => `${base}${serving ? `${folder}/${f.file}` : builtName(f)}`
        return [{ tag: 'style', attrs: { 'data-licensed-fonts': '' }, children: faceRules(faces.map((f) => ({ ...f, href: href(f) }))), injectTo: 'head' as const }]
      },
    },
  }
}
