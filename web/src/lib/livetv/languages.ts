import { get, set } from 'idb-keyval'
import type { Channel } from './types'

/* The languages a channel is in. A playlist may say, with `tvg-language`; iptv-org's public playlists don't, but
   iptv-org lists every feed's languages in its API, under the guide id their playlists give each channel
   ("ZeeTelugu.in@SD"). That list is fetched only when some channel has such an id and no language of its own,
   and kept for a week. As the apps' LiveLanguages. */

/** Languages by iptv-org channel id ("ZeeTelugu.in") and by feed ("ZeeTelugu.in@SD"), by English name. */
export type LanguageTable = Record<string, string[]>

export const feedsURL = 'https://iptv-org.github.io/api/feeds.json'
export const languagesURL = 'https://iptv-org.github.io/api/languages.json'
const cacheKey = 'flow.livetv.languages.v1'
const keepFor = 7 * 24 * 3_600_000

/** An iptv-org guide id: a channel id ending in a two-letter country, then perhaps "@" and the feed. */
const iptvOrgID = /^([A-Za-z0-9]+\.[a-z]{2})(?:@([A-Za-z0-9]+))?$/

const names = typeof Intl !== 'undefined' && 'DisplayNames' in Intl ? new Intl.DisplayNames(['en'], { type: 'language', fallback: 'none' }) : undefined

/** A code's English name, as the browser knows it ("tel" is Telugu). */
function nameOfCode(code: string): string | undefined {
  try {
    return names?.of(code.toLowerCase()) || undefined
  } catch {
    return undefined
  }
}

/** iptv-org's `languages.json`: names for the codes a browser doesn't know (Papiamento, Zazaki). */
export function readLanguageNames(body: unknown): Record<string, string> {
  const out: Record<string, string> = {}
  if (Array.isArray(body)) for (const l of body) if (l && typeof l.code === 'string' && typeof l.name === 'string' && l.name) out[l.code] = l.name
  return out
}

/** The table from iptv-org's `feeds.json`, naming each code by the browser, else by `fallbackNames`. "und"
 *  (undetermined) and codes nobody can name are left out. A channel's own entry takes its main feed's languages, or
 *  every feed's when none is marked main. */
export function readFeeds(body: unknown, fallbackNames: Record<string, string> = {}): LanguageTable {
  const table: LanguageTable = {}
  const main = new Set<string>()
  if (!Array.isArray(body)) return table
  const named = new Map<string, string | undefined>()
  const nameOf = (code: string) => {
    if (!named.has(code)) named.set(code, code === 'und' ? undefined : (nameOfCode(code) ?? fallbackNames[code]))
    return named.get(code)
  }
  for (const feed of body) {
    if (typeof feed !== 'object' || feed === null) continue
    const { channel, id, languages, is_main } = feed as Record<string, unknown>
    if (typeof channel !== 'string' || !Array.isArray(languages)) continue
    const list = [...new Set(languages.flatMap((l) => (typeof l === 'string' && l ? (nameOf(l) ?? []) : [])))]
    if (list.length === 0) continue
    if (typeof id === 'string') table[`${channel}@${id}`] = list
    if (is_main === true) {
      table[channel] = list
      main.add(channel)
    } else if (!main.has(channel)) {
      table[channel] = [...new Set([...(table[channel] ?? []), ...list])]
    }
  }
  return table
}

/** A language's English name from a two- or three-letter code; a name passes through, with a capital. */
export function languageName(value: string): string | undefined {
  const text = value.trim()
  if (!text || text.toLowerCase() === 'und') return undefined
  if (/^[a-z]{2,3}$/i.test(text)) return nameOfCode(text)
  return text.charAt(0).toUpperCase() + text.slice(1)
}

/** `tvg-language`, which may list several: "English;Hindi", "eng,hin". */
export function readTvgLanguage(attribute: string | undefined): string[] | undefined {
  if (!attribute) return undefined
  const list = [...new Set(attribute.split(/[;,|]/).flatMap((l) => languageName(l) ?? []))]
  return list.length > 0 ? list : undefined
}

/** The languages iptv-org gives a channel's guide id: its feed's, else the channel's. */
export function lookUp(epgID: string | undefined, table: LanguageTable): string[] | undefined {
  const m = epgID ? iptvOrgID.exec(epgID) : null
  if (!m) return undefined
  return (m[2] ? table[`${m[1]}@${m[2]}`] : undefined) ?? table[m[1]!]
}

/** Whether any channel needs the table: one with an iptv-org id and no language from its playlist. */
export const needsTable = (channels: Channel[]) => channels.some((c) => !c.languages && !!c.epgID && iptvOrgID.test(c.epgID))

/** The channels, with languages from the table where their playlist gave none. The same array when nothing changes. */
export function withLanguages(channels: Channel[], table: LanguageTable): Channel[] {
  let changed = false
  const out = channels.map((c) => {
    if (c.languages) return c
    const languages = lookUp(c.epgID, table)
    if (!languages) return c
    changed = true
    return { ...c, languages }
  })
  return changed ? out : channels
}

/** Every language the channels are in, by name: a hundred or more in a public playlist, so the order has to be one
 *  the viewer can look down. */
export function languagesOf(channels: Channel[]): { name: string; count: number }[] {
  const counts = new Map<string, number>()
  for (const c of channels) for (const l of c.languages ?? []) counts.set(l, (counts.get(l) ?? 0) + 1)
  return [...counts].map(([name, count]) => ({ name, count })).sort((a, b) => a.name.localeCompare(b.name))
}

/** iptv-org's table, from IndexedDB while it is under a week old, else downloaded. Undefined when neither works:
 *  the channels then have no languages, and Live TV carries on without the menu. */
/** The longest the list may take: it only fills in a menu, so a slow host mustn't hold anything up for long. */
export const languageDeadline = 10_000

export async function loadLanguageTable(signal?: AbortSignal, deadline = languageDeadline): Promise<LanguageTable | undefined> {
  let kept: { at: number; table: LanguageTable } | undefined
  try {
    kept = await get(cacheKey)
  } catch {
    kept = undefined
  }
  if (kept && Date.now() - kept.at < keepFor) return kept.table
  try {
    const limit = AbortSignal.timeout(deadline)
    const both = signal ? AbortSignal.any([signal, limit]) : limit
    const [feeds, languages] = await Promise.all([fetch(feedsURL, { signal: both }), fetch(languagesURL, { signal: both }).catch(() => undefined)])
    if (!feeds.ok) return kept?.table
    const fallback = languages?.ok ? readLanguageNames(await languages.json().catch(() => undefined)) : {}
    const table = readFeeds(await feeds.json(), fallback)
    if (Object.keys(table).length === 0) return kept?.table
    void set(cacheKey, { at: Date.now(), table }).catch(() => undefined)
    return table
  } catch {
    return kept?.table
  }
}
