import type { IPTVProviderConfig } from './types'

/* A small IPTV provider for the unit tests: what its two addresses answer, given to the code under test through `fetch`. */

export const testProvider: IPTVProviderConfig = { id: 'p', name: 'Test Channels', kind: 'm3u', url: 'https://iptv.test/channels.m3u', enabled: true, useForVOD: false }

const channels = [['one.news', 'Channel One'], ['sport.hd', 'Sport HD'], ['cinema', 'Cinema']] as const
export const testChannelNames = channels.map(([, name]) => name)

const time = (ms: number) => `${new Date(ms).toISOString().replace(/\D/g, '').slice(0, 14)} +0000`

/** Answers the playlist and the guide; `language` is what the playlist says of every channel. */
export const testFetch = (language?: string) => async (input: unknown): Promise<Response> => {
  const url = String(input instanceof Request ? input.url : input)
  if (url.endsWith('.m3u')) {
    return new Response(['#EXTM3U x-tvg-url="https://iptv.test/guide.xml"', ...channels.flatMap(([id, name], i) => [`#EXTINF:-1 tvg-id="${id}" tvg-chno="${i + 1}"${language ? ` tvg-language="${language}"` : ''} group-title="All",${name}`, `https://files.test/${id}.m3u8`])].join('\n'))
  }
  if (!url.endsWith('/guide.xml')) throw new TypeError(`Nothing answers ${url}`)
  const now = Date.now()
  return new Response(`<?xml version="1.0"?><tv>${channels.map(([id, name]) => `<channel id="${id}"><display-name>${name}</display-name></channel><programme start="${time(now - 1_800_000)}" stop="${time(now + 1_800_000)}" channel="${id}"><title>On Now</title></programme>`).join('')}</tv>`)
}
