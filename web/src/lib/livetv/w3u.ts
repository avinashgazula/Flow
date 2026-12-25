import { channelNamer } from './channelIDs'
import { isVOD, type M3UPlaylist } from './m3u'
import { LiveTVError } from './net'
import { splitSignIn } from './signIn'
import type { Channel } from './types'

/* A W3U list, after FlowKit's W3UParser (testdata/contracts/w3u.json holds both to it): JSON with `stations` (name, image,
   url, playInNatPlayer), in `groups` that can hold groups of their own. */

/** What a channel's address opens: a stream for the player, a web page for a browser, or `unsure` when the list says a player
 *  can open it but the address doesn't show what it is. */
export type ChannelLink = 'stream' | 'page' | 'unsure'

const streams = new Set(['m3u8', 'm3u', 'mpd', 'ts', 'mpegts', 'm2ts', 'mp4', 'm4v', 'mov', 'mkv', 'webm', 'avi', 'flv', 'mp3', 'aac', 'm4a'])
const pages = new Set(['html', 'htm', 'xhtml'])

/** Far past any real list: these only stop a broken or hostile one. */
const maxDepth = 8
const maxStations = 50_000

const webAddress = (text: string | undefined): URL | undefined => {
  try {
    const url = new URL(text ?? '')
    return (url.protocol === 'http:' || url.protocol === 'https:') && url.hostname ? url : undefined
  } catch {
    return undefined
  }
}

/** Judged by the address's own path, and by whether the list says it is for a player. An address inside another's query
 *  ("watch?src=….m3u8") belongs to that page, and isn't taken out of it. */
export function linkOf(url: string, playsNatively: boolean): ChannelLink {
  const file = webAddress(url)?.pathname.split('/').pop() ?? ''
  const ext = file.includes('.') ? file.slice(file.lastIndexOf('.') + 1).toLowerCase() : ''
  if (streams.has(ext)) return 'stream'
  if (pages.has(ext)) return 'page'
  return playsNatively ? 'unsure' : 'page'
}

/** A W3U is JSON and an M3U never is, so the first character tells them apart whatever the address ends in. */
export const looksLikeW3U = (text: string) => /^[\s\uFEFF]*[{[]/.test(text.slice(0, 64))

type Node = Record<string, unknown>
const asNode = (value: unknown): Node | undefined => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Node) : undefined)
const text = (value: unknown): string | undefined => (typeof value === 'string' ? value.trim() : typeof value === 'number' ? String(value) : '') || undefined
/** Lists write it as true, "true" and 1. */
const isTrue = (value: unknown) => value === true || ['true', '1', 'yes'].includes(text(value)?.toLowerCase() ?? '')

export function parseW3U(source: string, providerID: string, options: { defaultUserAgent?: string } = {}): M3UPlaylist {
  let root: unknown
  try {
    root = JSON.parse(source.replace(/^\uFEFF/, ''))
  } catch {
    throw new LiveTVError('This W3U list is damaged, so its channels can’t be read. Check the address, or ask whoever makes the list.')
  }
  const channels: Channel[] = []
  const vod: Channel[] = []
  const nameChannel = channelNamer(providerID)
  // Each address and name as first listed, so one that is in several groups stays one channel.
  const listed = new Map<string, Channel>()
  let count = 0
  let sawList = false

  const station = (value: unknown, path: string[]) => {
    count += 1
    const node = asNode(value)
    const address = text(node?.url)
    const url = webAddress(address)
    if (count > maxStations || !node || !address || !url) return
    const link = linkOf(address, isTrue(node.playInNatPlayer))
    const name = text(node.name) ?? url.hostname
    const group = path.length ? path.join(' › ') : 'Uncategorised'
    const film = link === 'stream' && isVOD(address, group)
    const key = `${film}|${name}|${address}`
    const before = listed.get(key)
    if (before) {
      if (!before.group.split(';').includes(group)) before.group += `;${group}`
      return
    }
    const logo = text(node.image)
    const channel: Channel = {
      id: nameChannel(undefined, name),
      providerID,
      name,
      group,
      logoURL: webAddress(logo) ? logo : undefined,
      // A page is opened as anyone would open it: without a name and password.
      streamURL: link === 'page' ? splitSignIn(address).url : address,
      userAgent: link === 'page' ? undefined : options.defaultUserAgent,
      hasCatchup: false,
      link,
    }
    listed.set(key, channel)
    ;(film ? vod : channels).push(channel)
  }

  const group = (value: unknown, path: string[], depth: number) => {
    // ";" separates the groups of one channel, so a name can't have it.
    const name = text(asNode(value)?.name)?.replaceAll(';', ',')
    read(value, name ? [...path, name] : path, depth)
  }

  const read = (value: unknown, path: string[], depth: number) => {
    if (depth > maxDepth) return
    if (Array.isArray(value)) {
      // A list with no name around it: stations, or groups, or both.
      for (const item of value) {
        const node = asNode(item)
        if (!node) continue
        if (Array.isArray(node.stations) || Array.isArray(node.groups)) group(node, path, depth + 1)
        else station(node, path)
      }
      if (depth === 0 && count > 0) sawList = true
      return
    }
    const node = asNode(value)
    if (Array.isArray(node?.stations)) {
      sawList = true
      for (const item of node.stations) station(item, path)
    }
    if (Array.isArray(node?.groups)) {
      sawList = true
      for (const item of node.groups) group(item, path, depth + 1)
    }
  }

  read(root, [], 0)
  if (!sawList) throw new LiveTVError('That address answered, but not with a list of channels. Check that it is the playlist’s own address.')
  return { channels, vod }
}
