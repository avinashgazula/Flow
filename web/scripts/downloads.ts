import { readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import type { Plugin } from 'vite'

// GitHub's latest endpoint excludes betas, and the build tag can predate published releases.
// Only link a public release once both installers have finished uploading.
export function installerTag(releases: unknown): string | undefined {
  if (!Array.isArray(releases)) return
  for (const release of releases) {
    if (release?.draft || typeof release?.tag_name !== 'string' || !/^v\d+\.\d+\.\d+(?:-[\w.-]+)?$/.test(release.tag_name)) continue
    if (Array.isArray(release.assets) && ['Marquee-macOS.zip', 'Marquee-tvOS.ipa'].every(name =>
      release.assets.some((asset: { name: string; state: string }) => asset?.name === name && asset.state === 'uploaded')
    )) return release.tag_name
  }
}

async function publishedTag() {
  try {
    const response = await fetch('https://api.github.com/repos/avinashgazula/Flow/releases', { signal: AbortSignal.timeout(5000) })
    if (response.ok) return installerTag(await response.json())
  } catch {
    // Offline builds retain the permanent releases link.
  }
}

export function downloads(): Plugin {
  let page = ''
  let tagRequest: Promise<string | undefined> | undefined
  async function render() {
    const html = readFileSync(page, 'utf8')
    const tag = await (tagRequest ??= publishedTag())
    if (!tag) return html
    const base = 'https://github.com/avinashgazula/Flow/releases/download/' + tag
    return html
      .replace('<!-- version -->', tag + ' · ')
      .replace('<!-- mac -->', `<a class="pill solid" href="${base}/Marquee-macOS.zip">Download for Mac (ZIP)</a>`)
      .replace('<!-- tv -->', `<a class="pill solid" href="${base}/Marquee-tvOS.ipa">Download for Apple TV (IPA)</a>`)
  }
  return {
    name: 'marquee-downloads',
    configResolved(config) {
      page = resolve(config.root, 'public/about/index.html')
    },
    configureServer(server) {
      server.middlewares.use((req, res, next) => {
        const path = req.url?.split('?')[0]
        const about = server.config.base + 'about/'
        if (path !== about && path !== about + 'index.html') return next()
        res.setHeader('Content-Type', 'text/html; charset=utf-8')
        void render().then(html => res.end(html), next)
      })
    },
    async writeBundle({ dir }) {
      if (dir) writeFileSync(resolve(dir, 'about/index.html'), await render())
    },
  }
}
