import type { Channel, Programme } from '../../lib/livetv/types'
import type { PlaybackError } from '../player/errors'

/* What the Live TV screens decide, apart from drawing it: groups, the favourites chip, search, the
   guide's window and a programme's timing line. Wording follows the apps (LiveTVView, GuideView). */

/** The chip for the viewer's starred channels. Not a group name a provider could use. */
export const favouritesGroup = '*favourites'

/** The groups a channel belongs to. Public playlists name several at once ("Entertainment;Movies;Music"), and the channel is
 *  in each of them, not in one group of that whole name. */
export function groupsIn(channel: Channel): string[] {
  if (!channel.group.includes(';')) return [channel.group]
  const names = [...new Set(channel.group.split(';').map((g) => g.trim()).filter(Boolean))]
  return names.length > 0 ? names : [channel.group]
}

/** Group names in the order the channels first use them. */
export function groupsOf(channels: Channel[]): string[] {
  const seen = new Set<string>()
  const out: string[] = []
  for (const c of channels) for (const g of groupsIn(c)) if (!seen.has(g)) (seen.add(g), out.push(g))
  return out
}

/** The most groups shown as a row of chips. A longer row can't be read at a glance, so past this they are a menu. */
export const mostChips = 8

/** The Category menu's choices: everything, the starred channels when there are any, then the groups by name. */
export function categoryOptions(groups: string[], hasFavourites: boolean): { id: string; label: string }[] {
  const byName = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' })
  return [
    { id: '', label: 'All Categories' },
    ...(hasFavourites ? [{ id: favouritesGroup, label: 'Favourites' }] : []),
    ...[...groups].sort(byName.compare).map((g) => ({ id: g, label: g })),
  ]
}

/** Group names that have at least one channel matching the search, as Hide Empty Groups asks. With no search every
 *  group has its channels, so this is `groupsOf`. */
export function groupsMatching(channels: Channel[], search: string): string[] {
  const needle = search.trim().toLowerCase()
  return groupsOf(needle ? channels.filter((c) => c.name.toLowerCase().includes(needle)) : channels)
}

export interface ViewFilter {
  group?: string
  favourites: ReadonlySet<string>
  search: string
}

/** The channels to show. With the last favourite gone its chip is too, so the list falls back to every
 *  channel rather than staying blank. */
export function visibleChannels(channels: Channel[], { group, favourites, search }: ViewFilter): Channel[] {
  let list = channels
  if (group === favouritesGroup) {
    const starred = channels.filter((c) => favourites.has(c.id))
    if (starred.length > 0) list = starred
  } else if (group) {
    list = channels.filter((c) => groupsIn(c).includes(group))
  }
  const needle = search.trim().toLowerCase()
  return needle ? list.filter((c) => c.name.toLowerCase().includes(needle)) : list
}

/** The channel `offset` places along the lineup, wrapping at either end. Undefined when there is nowhere to go. */
export function neighbour(lineup: Channel[], currentID: string, offset: number): Channel | undefined {
  if (lineup.length < 2) return undefined
  const at = lineup.findIndex((c) => c.id === currentID)
  if (at < 0) return lineup[0]
  return lineup[(((at + offset) % lineup.length) + lineup.length) % lineup.length]
}

/** Up to two capitals from a channel's name: what stands in for a missing logo. */
export function monogram(name: string): string {
  const words = name.replace(/[^\p{L}\p{N}\s]/gu, ' ').split(/\s+/).filter(Boolean)
  if (words.length === 0) return '?'
  const letters = words.length === 1 ? [...words[0]!].slice(0, 2) : [[...words[0]!][0]!, [...words[1]!][0]!]
  return letters.join('').toUpperCase()
}

const halfHour = 30 * 60_000

/** Where the guide starts: the half hour before now, then another half hour back, so what is on has begun. */
export const guideStart = (now: number) => Math.floor(now / halfHour) * halfHour - halfHour

export const guideHours = 12

const clock = new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' })
export const timeText = (ms: number) => clock.format(ms)
export const timeRange = (p: Pick<Programme, 'start' | 'end'>) => `${timeText(p.start)} – ${timeText(p.end)}`

const isSameDay = (a: number, b: number) => new Date(a).toDateString() === new Date(b).toDateString()

/** "7:00 – 8:00 PM · 23 min left of 60", "Starts in 1 h 5 min" or "Ended", as the apps word it. */
export function timingText(p: Programme, now: number): string {
  const day = isSameDay(p.start, now) ? '' : `${new Date(p.start).toLocaleDateString(undefined, { weekday: 'long' })} · `
  const range = timeRange(p)
  const minutes = Math.round((p.end - p.start) / 60_000)
  if (p.start > now) {
    const until = Math.floor((p.start - now) / 60_000)
    const starts = until < 60 ? `Starts in ${Math.max(1, until)} min` : `Starts in ${Math.floor(until / 60)} h ${until % 60} min`
    return `${day}${range} · ${starts}`
  }
  if (p.end <= now) return `${day}${range} · Ended`
  const left = Math.floor((p.end - now) / 60_000)
  return `${range} · ${Math.max(1, left)} min left of ${minutes}`
}

/** True when a stream's address names its server by IP number rather than by name. */
export function isIPAddressURL(url: string): boolean {
  try {
    const host = new URL(url).hostname.replace(/^\[|\]$/g, '')
    return /^\d{1,3}(?:\.\d{1,3}){3}$/.test(host) || host.includes(':')
  } catch {
    return false
  }
}

/** What to tell the viewer when a channel didn't open, in words that say what to do. `gone` is true when the channel's
 *  own address answered that there is nothing there, which no proxy can change. */
export function failureMessage(
  channel: Pick<Channel, 'name' | 'streamURL'>,
  last: PlaybackError | undefined,
  opened: { skippedTransportStream: boolean; problem?: string; gone?: boolean },
  proxySet: boolean,
  /** The proxy's own words for turning the channel away (` It said: “…”`), when it gave any. */
  proxySaid = '',
): string {
  if (opened.gone) return `${channel.name} isn’t available: its link no longer leads to a stream. It may be off air, or the playlist may be out of date. Try another channel, or this one later.`
  if (opened.problem && !last) return opened.problem
  if (!last) {
    return opened.skippedTransportStream
      ? `${channel.name} is a raw MPEG-TS stream, which a browser can’t play, and its provider doesn’t offer an HLS version. Ask your provider for .m3u8 streams.`
      : `${channel.name} can’t be opened. Check its address in Settings → Live TV.`
  }
  if (/networkError|timed out/i.test(last.detail ?? '')) {
    if (!proxySet) return `${channel.name} didn’t start. It may be off air, or its provider doesn’t let web pages play it (it sends no CORS headers, or it is http:// on an https page). Add a stream proxy in Settings → Playback to try it that way.`
    // Cloudflare won't let a Worker fetch an address given as an IP number, and older Workers pass on its bare code.
    if (isIPAddressURL(channel.streamURL) && (!proxySaid || proxySaid.includes('1003'))) {
      return `${channel.name}’s address is an IP number, which a Cloudflare Worker can’t fetch, so it can’t play on the web through your proxy. Play it in the Marquee app, or use a proxy that isn’t on Cloudflare, such as MediaFlow Proxy.`
    }
    if (proxySaid) return `${channel.name} didn’t start: your stream proxy turned it away.${proxySaid}`
    const tried = `${channel.name} didn’t start, directly or through your stream proxy. It may be off air, limited to its own country, or out of the proxy’s reach.`
    // A proxy that says nothing about an http:// or custom-port address may still be one that only fetches https.
    return /^http:|^https?:\/\/[^/?#]*:\d+/i.test(channel.streamURL) ? `${tried} Its address uses http:// or its own port, so your proxy has to allow that: the Marquee Worker does once it has a TOKEN.` : `${tried} Try another channel, or this one later.`
  }
  return last.message
}
