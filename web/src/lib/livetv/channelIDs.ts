import type { Channel } from './types'

/* How a playlist's channels are named in the viewer's favourites and recents, after FlowKit's ChannelIDs
   (testdata/contracts/live-channel-ids.json holds both to it). An M3U gives a channel no id of its own, and its place in
   the list won't do for one: a single channel added at the top would move every other, and every favourite with them. */

/** Names channels in playlist order: the guide id and the name, with repeats of the same pair numbered. */
export function channelNamer(providerID: string) {
  const seen = new Map<string, number>()
  return (tvgID: string | undefined, name: string) => {
    const id = `${providerID}:${tvgID ?? ''}|${name}`
    const count = (seen.get(id) ?? 0) + 1
    seen.set(id, count)
    return count === 1 ? id : `${id}#${count}`
  }
}

/** `saved` with ids that no longer name a channel moved to the one they meant: ids from before this rule
 *  (`provider:guide id or name:place in the list`), and channels whose name has changed but not their guide id. An id
 *  nothing answers to stays, since its provider may only be out of reach today. The same array when nothing changes. */
export function currentIDs(saved: string[], channels: Channel[]): string[] {
  const known = new Set(channels.map((c) => c.id))
  if (saved.every((id) => known.has(id))) return saved
  const providers = [...new Set(channels.map((c) => c.providerID))]
  const next = [...new Set(saved.map((id) => (known.has(id) ? id : (meantBy(id, providers, channels) ?? id))))]
  return next.length === saved.length && next.every((id, i) => id === saved[i]) ? saved : next
}

function meantBy(id: string, providers: string[], channels: Channel[]): string | undefined {
  const provider = providers.find((p) => id.startsWith(`${p}:`))
  if (provider === undefined) return undefined
  const rest = id.slice(provider.length + 1)
  const own = channels.filter((c) => c.providerID === provider)
  const bar = rest.indexOf('|')
  if (bar >= 0) {
    const same = bar === 0 ? [] : own.filter((c) => c.epgID === rest.slice(0, bar))
    return same.length === 1 ? same[0]!.id : undefined
  }
  const old = /^(.*):(\d+)$/s.exec(rest)
  if (!old) return undefined
  const place = Number(old[2])
  // Several channels can share a guide id (an HD and an SD one): the nearest to where it was is the likeliest.
  let best: Channel | undefined
  const away = (c: Channel) => Math.abs(c.playlistIndex! - place)
  for (const c of own) {
    if (c.playlistIndex === undefined || (c.epgID ?? c.name) !== old[1]) continue
    if (!best || away(c) < away(best) || (away(c) === away(best) && c.playlistIndex < best.playlistIndex!)) best = c
  }
  return best?.id
}
