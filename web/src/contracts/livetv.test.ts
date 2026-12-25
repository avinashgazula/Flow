import { currentIDs } from '../lib/livetv/channelIDs'
import { parseM3U } from '../lib/livetv/m3u'
import { linkOf, parseW3U } from '../lib/livetv/w3u'
import { contract } from './support'

// Through the playlist parser, so the ids are the ones channels really get.
contract('live-channel-ids', ({ op, input }) => {
  const lines = (input.channels as { tvgID?: string; name: string }[]).map((c, i) => `#EXTINF:-1${c.tvgID ? ` tvg-id="${c.tvgID}"` : ''},${c.name}\nhttps://example.com/${i}.ts`)
  const { channels } = parseM3U(`#EXTM3U\n${lines.join('\n')}`, input.provider)
  if (op === 'ids') return channels.map((c) => c.id)
  if (op === 'current') return currentIDs(input.saved, channels)
  throw new Error(`unknown op ${op}`)
})

contract('m3u', ({ op, input }) => {
  if (op !== 'parse') throw new Error(`unknown op ${op}`)
  const { channels, epgURL } = parseM3U(input.text, 'p', { baseURL: input.base })
  return { ...(epgURL && { epg: epgURL }), channels: channels.map(({ name, streamURL, userAgent }) => ({ name, url: streamURL, ...(userAgent && { userAgent }) })) }
})

contract('w3u', ({ op, input }) => {
  if (op === 'link') return linkOf(input.url, input.native)
  if (op !== 'parse') throw new Error(`unknown op ${op}`)
  try {
    const { channels } = parseW3U(input.text ?? JSON.stringify(input.list), 'p')
    return channels.map(({ id, name, group, link, streamURL, logoURL }) => ({ id, name, group, link, url: streamURL, logo: logoURL }))
  } catch {
    return 'refused'
  }
})
