import { currentIDs } from '../lib/livetv/channelIDs'
import { parseM3U } from '../lib/livetv/m3u'
import { contract } from './support'

// Through the playlist parser, so the ids are the ones channels really get.
contract('live-channel-ids', ({ op, input }) => {
  const lines = (input.channels as { tvgID?: string; name: string }[]).map((c, i) => `#EXTINF:-1${c.tvgID ? ` tvg-id="${c.tvgID}"` : ''},${c.name}\nhttps://example.com/${i}.ts`)
  const { channels } = parseM3U(`#EXTM3U\n${lines.join('\n')}`, input.provider)
  if (op === 'ids') return channels.map((c) => c.id)
  if (op === 'current') return currentIDs(input.saved, channels)
  throw new Error(`unknown op ${op}`)
})
