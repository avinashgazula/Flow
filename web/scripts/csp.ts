/* What the page may run and load, written into the built index.html. The site keeps the viewer's sign-ins in the browser, so a
   script that got in some other way must not run: only the site's own files do, and the scripts written in index.html itself,
   each by its fingerprint. Pictures, streams and servers stay open, because they are the viewer's own and can be anywhere.
   GitHub Pages sends no headers of ours, so the policy is a meta tag. Build only: `vite dev` writes scripts of its own. */
import { createHash } from 'node:crypto'
import type { Plugin } from 'vite'

/** The fingerprints of the scripts written in a page, as the policy names them. */
export function inlineScripts(html: string): string[] {
  return [...html.matchAll(/<script(?![^>]*\ssrc=)[^>]*>([\s\S]*?)<\/script>/g)].map(([, code]) => `'sha256-${createHash('sha256').update(code ?? '').digest('base64')}'`)
}

export function policy(html: string): string {
  return [
    `default-src 'self'`,
    // WebAssembly is the remuxer, the sound decoders and styled subtitles.
    `script-src 'self' 'wasm-unsafe-eval' ${inlineScripts(html).join(' ')}`.trim(),
    `worker-src 'self' blob:`,
    `style-src 'self' 'unsafe-inline'`,
    `font-src 'self' data: blob:`,
    `img-src * data: blob:`,
    `media-src * data: blob:`,
    `connect-src * data: blob:`,
    // Trailers, and Live TV channels that are web pages, which a playlist can name anywhere. Those are always sandboxed
    // (WebChannel.tsx).
    `frame-src https:`,
    `object-src 'none'`,
    `base-uri 'self'`,
    `form-action 'self'`,
  ].join('; ')
}

export function csp(): Plugin {
  return {
    name: 'flow-csp',
    apply: 'build',
    transformIndexHtml: {
      // Last, when the scripts in the page are the ones it ships with.
      order: 'post',
      // Straight after the character set, which has to be in the page's first kilobyte.
      handler: (html) => {
        const at = html.search(/<meta charset=[^>]*>/i)
        if (at < 0) throw new Error('index.html needs its <meta charset> for the policy to follow')
        const end = html.indexOf('>', at) + 1
        return `${html.slice(0, end)}\n    <meta http-equiv="Content-Security-Policy" content="${policy(html)}" />${html.slice(end)}`
      },
    },
  }
}
