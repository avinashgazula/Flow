import type { Route } from '@playwright/test'
import { readFile } from 'node:fs/promises'
import { dirname, join, normalize } from 'node:path'
import { fileURLToPath } from 'node:url'
import { recordedAt } from './recordings'

/* The services a viewer brings themselves: a stream add-on, an IPTV provider and the server their files are on. They answer in
   those services' own formats at addresses of their own, so the site's clients do all their usual work. The film is a minute of
   colour bars whatever is asked for. */

const here = dirname(fileURLToPath(import.meta.url))
const hls = join(here, 'fixtures', 'hls')
const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-expose-headers': '*', 'cache-control': 'no-store' }

export const addonURL = 'https://addon.test/manifest.json'
export const addonManifest = { id: 'test.addon', name: 'Test Add-on', version: '1.0.0', description: 'The browser tests’ add-on', types: ['movie', 'series'], idPrefixes: ['tt'], resources: ['stream'] }
export const playlistURL = 'https://iptv.test/channels.m3u'
const files = 'https://files.test'

/** The add-on's rows, best first, named the way add-ons name releases. */
const streams = [
  { name: 'Test Add-on\n1080p', release: '1080p.WEB-DL.AAC.H264', about: 'WEB-DL\n🔊 AAC\n📦 3.98 GB\n🌎 English', path: 'hls/master.m3u8' },
  { name: 'Test Add-on\n4K', release: '2160p.WEB-DL.AAC.H264', about: 'WEB-DL\n🔊 AAC\n📦 18.2 GB\n🌎 English', path: 'hls/master.m3u8?2160' },
  { name: 'Test Add-on\n1080p', release: '1080p.BluRay.DTS-HD.MA.7.1.x264', about: 'BluRay\n🔊 DTS-HD MA 7.1\n📦 12.4 GB\n🌎 English • Spanish', path: 'hls/master.m3u8?dts' },
  { name: 'Test Add-on\n720p', release: '720p.WEBRip.AAC.2.0.x264', about: 'WEBRip\n🔊 AAC 2.0\n📦 1.18 GB\n🌎 English • Hindi📝 English • Arabic • Thai', path: 'hls/master.m3u8?720' },
  { name: 'Test Add-on\n720p', release: '720p.HDTV.AAC.2.0.x264', about: 'HDTV\n🔊 AAC 2.0\n📦 0.9 GB\n🌎 English • French • German • Swedish • Hindi', path: 'hls/master.m3u8?hdtv' },
]
/** How the add-on marks the row the visitor last played, so the same one is found for the next episode. */
export const playedBefore = 'test-0'

const channels = [
  ['one.news', 'Channel One News', 'News'], ['world.news', 'World Report', 'News'], ['cinema.one', 'Cinema One', 'Movies'], ['classics', 'Classic Films', 'Movies'],
  ['sport.one', 'Sport One', 'Sports'], ['sport.two', 'Sport Two', 'Sports'], ['earth', 'Planet Earth', 'Documentary'], ['kids', 'Kids Club', 'Kids'], ['music', 'Music Box', 'Music'],
] as const

const playlist = () =>
  [`#EXTM3U x-tvg-url="https://iptv.test/guide.xml"`, ...channels.flatMap(([id, name, group], i) => [`#EXTINF:-1 tvg-id="${id}" tvg-chno="${i + 1}" tvg-language="English" group-title="${group}",${name}`, `${files}/hls/master.m3u8?channel=${i + 1}`])].join('\n')

/** Half-hour to hour-and-a-half programmes from a little before the pages' clock to well after it. */
function guide(): string {
  const stamp = (ms: number) => `${new Date(ms).toISOString().replace(/\D/g, '').slice(0, 14)} +0000`
  const programmes = channels.flatMap(([id, name], channel) => {
    let start = Date.parse(recordedAt) - 1_800_000 - (channel % 3) * 600_000
    return Array.from({ length: 16 }, (_, n) => {
      const end = start + (30 + ((n + channel) % 3) * 30) * 60_000
      const row = `<programme start="${stamp(start)}" stop="${stamp(end)}" channel="${id}"><title>${name}, Part ${n + 1}</title><desc>On ${name}.</desc></programme>`
      start = end
      return row
    })
  })
  return `<?xml version="1.0" encoding="UTF-8"?><tv>${channels.map(([id, name]) => `<channel id="${id}"><display-name>${name}</display-name></channel>`).join('')}${programmes.join('')}</tv>`
}

const types: Record<string, string> = { '.m3u8': 'application/vnd.apple.mpegurl', '.mp4': 'video/mp4', '.m4s': 'video/iso.segment', '.vtt': 'text/vtt' }

/** Answers `route` if it is for one of these services. */
export async function serve(route: Route, url: URL): Promise<boolean> {
  const reply = (body: string | Buffer, type: string) => route.fulfill({ status: 200, body, headers: { ...cors, 'content-type': type } })
  if (route.request().method() === 'OPTIONS' && url.hostname.endsWith('.test')) return route.fulfill({ status: 204, headers: cors }).then(() => true)
  if (url.hostname === 'addon.test') {
    if (url.pathname === '/manifest.json') await reply(JSON.stringify(addonManifest), 'application/json')
    else {
      const id = decodeURIComponent(url.pathname).split('/').pop()!.replace('.json', '').replaceAll(':', '.')
      await reply(JSON.stringify({ streams: streams.map((s, i) => ({ name: s.name, description: s.about, url: `${files}/${s.path}`, behaviorHints: { filename: `${id}.${s.release}.mkv`, bingeGroup: `test-${i}` } })) }), 'application/json')
    }
    return true
  }
  if (url.hostname === 'iptv.test') {
    await (url.pathname === '/guide.xml' ? reply(guide(), 'application/xml') : reply(playlist(), 'audio/x-mpegurl'))
    return true
  }
  if (url.hostname === 'files.test') {
    const file = normalize(url.pathname.replace(/^\/hls\//, ''))
    try {
      if (file.startsWith('..')) throw new Error('outside the folder')
      await reply(await readFile(join(hls, file)), types[file.slice(file.lastIndexOf('.'))] ?? 'application/octet-stream')
    } catch {
      await route.fulfill({ status: 404, headers: cors })
    }
    return true
  }
  return false
}
