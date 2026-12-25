import { useSyncExternalStore } from 'react'
import { learn, planFor } from './access'
import { fingerprint, isFresh, readCache, retryAfter, writeCache, clearCache, type LiveCache } from './cache'
import { isEmptyEPG, mergeEPG } from './epg'
import { keepSavedChannels } from './favourites'
import type { GuideRequest, GuideResponse } from './epg.worker'
import { loadLanguageTable, needsTable, withLanguages } from './languages'
import { parseM3U } from './m3u'
import { looksLikeW3U, parseW3U } from './w3u'
import { fetchPlanned, LiveTVError } from './net'
import { emptyEPG, type Channel, type EPG, type IPTVProviderConfig } from './types'
import { splitSignIn, withSignIn } from './signIn'
import { readXMLTV } from './xmltv'
import { XtreamClient } from './xtream'

/* Loads channels and the guide from every enabled provider, as the apps' LiveTVStore does: playlists
   first so the list can show, then the guide for the hours Marquee displays. What was downloaded is kept in
   IndexedDB until the refresh time passes. */

export interface LiveState {
  status: 'idle' | 'loading' | 'ready'
  channels: Channel[]
  epg: EPG
  /** Why a provider's channels couldn't be loaded, in words for the viewer. */
  error?: string
  /** Why the guide couldn't be loaded; the channels still play. */
  guideError?: string
  /** When the channels and guide were downloaded. */
  loadedAt?: number
  /** A newer download is under way behind what is shown. */
  refreshing: boolean
  /** The providers that didn't answer: theirs is what is missing, or left from before. */
  missing?: LiveCache['missing']
}

const idle: LiveState = { status: 'idle', channels: [], epg: emptyEPG(), refreshing: false }
let state: LiveState = idle
const listeners = new Set<() => void>()
const publish = (patch: Partial<LiveState>) => {
  state = { ...state, ...patch }
  listeners.forEach((l) => l())
}

export const liveState = () => state
export const subscribeLive = (listener: () => void) => {
  listeners.add(listener)
  return () => void listeners.delete(listener)
}
export const useLiveTV = (): LiveState => useSyncExternalStore(subscribeLive, liveState, liveState)

/** The hours of guide kept: a little behind, so a programme that has just started still has its start. */
const guideWindow = (now: number) => ({ from: now - 3 * 3_600_000, to: now + 36 * 3_600_000 })

const byNumberThenName = (a: Channel, b: Channel) => (a.number ?? Infinity) - (b.number ?? Infinity) || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)

/** The channels with their languages filled in from iptv-org's list, when some need it and the list can be had. */
async function addLanguages(channels: Channel[], signal: AbortSignal): Promise<Channel[]> {
  if (!needsTable(channels)) return channels
  const table = await loadLanguageTable(signal)
  return table ? withLanguages(channels, table) : channels
}

/** One provider's channels, and where its playlist says the guide is. */
async function loadChannels(config: IPTVProviderConfig, signal: AbortSignal): Promise<{ channels: Channel[]; epgURL?: string }> {
  if (config.kind === 'xtream') {
    const client = new XtreamClient(config, planFor, { signal })
    return { channels: await client.channels(), epgURL: client.epgURL() }
  }
  const signed = (url: string) => withSignIn(url, config.url, config)
  const address = signed(config.url)
  const fetched = await fetchPlanned(address, planFor(address), { signal, timeoutMs: 60_000 })
  learn(config.url, fetched)
  // Where it was in the end, as far as can be told: an address in it can be written relative to there. Without a sign-in,
  // which `signed` adds back where it belongs.
  const origin = splitSignIn((!fetched.viaProxy && fetched.response.url) || config.url).url
  const text = await fetched.response.text()
  const playlist = looksLikeW3U(text)
    ? parseW3U(text, config.id, { defaultUserAgent: config.userAgent })
    : parseM3U(text, config.id, { defaultUserAgent: config.userAgent, baseURL: origin })
  // A page is never told the sign-in, not even one on the same server.
  return { channels: playlist.channels.map((c) => (c.link === 'page' ? c : { ...c, streamURL: signed(c.streamURL) })), epgURL: playlist.epgURL }
}

/** Reads a guide in a worker where there is one, else here. */
async function loadGuide(url: string, keep: { from: number; to: number; channels: string[] }, signal: AbortSignal): Promise<EPG> {
  const plan = planFor(url)
  if (plan.problem) throw new LiveTVError(plan.problem)
  const answer = await runGuide({ url, attempts: plan.attempts, keep }, signal)
  if (!answer.ok) throw new LiveTVError(answer.message)
  learn(url, answer)
  return answer.epg
}

async function runGuide(request: GuideRequest, signal: AbortSignal): Promise<GuideResponse> {
  if (typeof Worker === 'undefined') {
    try {
      const fetched = await fetchPlanned(request.url, { attempts: request.attempts }, { signal, timeoutMs: 120_000 })
      const epg = await readXMLTV(fetched.response.body!, { ...request.keep, channels: request.keep.channels ? new Set(request.keep.channels) : undefined }, signal)
      return { ok: true, epg, viaProxy: fetched.viaProxy, directBlocked: fetched.directBlocked }
    } catch (error) {
      if (signal.aborted) throw error
      return { ok: false, message: error instanceof Error ? error.message : 'The guide couldn’t be read.' }
    }
  }
  return new Promise<GuideResponse>((resolve, reject) => {
    const worker = new Worker(new URL('./epg.worker.ts', import.meta.url), { type: 'module' })
    const stop = () => {
      worker.terminate()
      reject(signal.reason ?? new DOMException('Aborted', 'AbortError'))
    }
    if (signal.aborted) return stop()
    signal.addEventListener('abort', stop, { once: true })
    worker.onmessage = (event: MessageEvent<GuideResponse>) => {
      signal.removeEventListener('abort', stop)
      worker.terminate()
      resolve(event.data)
    }
    worker.onerror = () => {
      signal.removeEventListener('abort', stop)
      worker.terminate()
      resolve({ ok: false, message: 'The guide couldn’t be read in this browser. Try a current Chrome, Edge, Safari or Firefox.' })
    }
    worker.postMessage(request)
  })
}

/** A short name for this set of providers: what a kept download belongs to. */
export const providersKey = (enabled: IPTVProviderConfig[]) =>
  fingerprint(enabled.map((p) => [p.id, p.kind, p.url, p.epgURL ?? '', p.username ?? '', p.password ?? ''].join('\u0001')).join('\u0002'))

let running: AbortController | undefined
let loadedKey = ''

export interface LoadOptions {
  refreshHours: number
  /** Download again even if what is kept is new enough. */
  force?: boolean
}

/** Loads Live TV for these providers. Called again for the same providers it does nothing unless `force`
 *  is set or the refresh time has passed. A provider that didn't answer is asked again by itself after a few minutes, and
 *  keeps the channels it had until it does: one that is down must not empty its part of the list for half a day. */
export async function loadLiveTV(providers: IPTVProviderConfig[], { refreshHours, force = false }: LoadOptions): Promise<void> {
  const enabled = providers.filter((p) => p.enabled)
  const key = providersKey(enabled)
  const now = Date.now()
  const isNew = (kept: { epg: EPG }, at: number) => isFresh(at, refreshHours, now, !isEmptyEPG(kept.epg))
  const canWait = (missing: LiveCache['missing']) => !missing || (now - missing.triedAt < retryAfter && missing.triedAt <= now + 60_000)
  if (!force && key === loadedKey && state.status === 'ready' && state.loadedAt !== undefined && isNew(state, state.loadedAt) && canWait(state.missing)) return
  running?.abort()
  const controller = new AbortController()
  running = controller
  const { signal } = controller
  const sameProviders = key === loadedKey
  loadedKey = key

  if (enabled.length === 0) {
    publish({ ...idle, error: undefined, guideError: undefined, missing: undefined, status: 'ready', loadedAt: now })
    return
  }

  // What was kept paints at once. If it is new enough that is all there is to do.
  const cached = force ? undefined : await readCache(key)
  if (signal.aborted) return
  if (cached) {
    keepSavedChannels(cached.channels)
    publish({ status: 'ready', channels: cached.channels, epg: cached.epg, error: undefined, guideError: undefined, loadedAt: cached.at, refreshing: false, missing: cached.missing })
    if (isNew(cached, cached.at) && canWait(cached.missing)) {
      // Channels kept from before languages were looked up get them now, and are kept with them.
      const named = await addLanguages(cached.channels, signal)
      if (signal.aborted || named === cached.channels) return
      publish({ channels: named })
      void writeCache(key, { ...cached, channels: named })
      return
    }
  }
  // A refresh of what is on screen keeps it there; a first load shows the loading state.
  if (!cached && !(sameProviders && state.channels.length)) publish({ status: 'loading', channels: [], epg: emptyEPG(), error: undefined, guideError: undefined, loadedAt: undefined, missing: undefined })
  publish({ refreshing: true })

  // What these same providers gave last time.
  const before = { channels: state.channels, epg: state.epg, at: state.loadedAt, missing: state.missing }
  // While the rest is new enough, only the ones that didn't answer are asked.
  const onlyMissing = !force && before.missing !== undefined && before.at !== undefined && isNew(before, before.at)
  const asked = onlyMissing ? enabled.filter((p) => before.missing!.ids.includes(p.id)) : enabled
  const settled = await Promise.allSettled(asked.map(async (p) => ({ config: p, ...(await loadChannels(p, signal)) })))
  if (signal.aborted) return
  const loaded = settled.flatMap((r) => (r.status === 'fulfilled' ? [r.value] : []))
  const errors = settled.flatMap((r) => (r.status === 'rejected' ? [r.reason instanceof Error ? r.reason.message : 'Couldn’t load the channels.'] : []))
  const answered = new Set(loaded.map((l) => l.config.id))
  const failed = asked.filter((p) => !answered.has(p.id)).map((p) => p.id)
  const missing = failed.length > 0 ? { ids: failed, triedAt: Date.now() } : undefined
  // A provider that gave nothing keeps what it gave last time (offline, a provider down).
  const channels = [...loaded.flatMap((l) => l.channels), ...before.channels.filter((c) => !answered.has(c.providerID))].sort(byNumberThenName)
  if (loaded.length === 0) {
    publish({ status: 'ready', error: errors[0], refreshing: false, missing })
    if (cached) void writeCache(key, { ...cached, missing })
    return
  }
  // An answer with no channels in it doesn't wipe the list the viewer is looking at.
  if (channels.length === 0 && state.channels.length > 0) {
    publish({ status: 'ready', error: errors[0], refreshing: false, missing })
    return
  }
  keepSavedChannels(channels)
  publish({ status: 'ready', channels, error: errors[0], guideError: undefined, missing })

  // Languages come on their own time, so neither the channels nor the guide nor what is kept waits for them.
  const listed = channels
  // Set once the guide is kept, so languages that come later are kept with it.
  let cacheable: Omit<LiveCache, 'channels'> | undefined
  void addLanguages(listed, signal).then((named) => {
    // Only for the list still on screen: a newer load, or a refresh that found another list, has the say.
    if (signal.aborted || named === listed || state.channels !== listed) return
    publish({ channels: named })
    if (cacheable) void writeCache(key, { ...cacheable, channels: named })
  })

  // The guide, for the channels there are: a guide lists far more than a playlist uses.
  const wanted = [...new Set(channels.flatMap((c) => (c.epgID ? [c.epgID.toLowerCase()] : [])))]
  const window = guideWindow(Date.now())
  let epg = emptyEPG()
  const guideErrors: string[] = []
  if (wanted.length > 0) {
    await Promise.all(
      loaded.map(async (l) => {
        const url = l.config.epgURL || l.epgURL
        if (!url) return
        try {
          epg = mergeEPG(epg, await loadGuide(l.config.kind === 'm3u' ? withSignIn(url, l.config.url, l.config) : url, { ...window, channels: wanted }, signal))
        } catch (error) {
          if (signal.aborted) return
          guideErrors.push(error instanceof Error ? error.message : 'Couldn’t load the guide.')
        }
      }),
    )
  }
  if (signal.aborted) return
  // The guide from before stays for the providers that weren't asked or didn't answer: showing none over a good one would
  // hide it until the next refresh. A new guide comes first where both have the hour.
  if (onlyMissing || missing || guideErrors.length > 0) epg = keepingGuide(epg, before.epg, new Set(wanted), window.from)
  // Asking only for what was missing doesn't make the rest any newer.
  const at = onlyMissing ? before.at! : Date.now()
  publish({ epg, guideError: guideErrors[0], loadedAt: at, refreshing: false })
  if (channels.length > 0 && guideErrors.length === 0) {
    cacheable = { at, epg, missing }
    // Languages that came first are kept with the channels.
    void writeCache(key, { ...cacheable, channels: state.channels === listed || state.channels.length === 0 ? channels : state.channels })
  }
}

/** A new guide with the old one behind it, for the channels it says nothing of. */
function keepingGuide(fresh: EPG, old: EPG, wanted: ReadonlySet<string>, from: number): EPG {
  const kept = Object.entries(old.programmes).flatMap(([id, list]) => {
    if (fresh.programmes[id] || !wanted.has(id)) return []
    const left = list.filter((p) => p.end > from)
    return left.length > 0 ? [[id, left] as const] : []
  })
  return { programmes: { ...Object.fromEntries(kept), ...fresh.programmes }, displayNames: { ...old.displayNames, ...fresh.displayNames } }
}

/** A refresh the viewer asked for. */
export const refreshLiveTV = (providers: IPTVProviderConfig[], refreshHours: number) => loadLiveTV(providers, { refreshHours, force: true })

/** Forgets what was kept (a provider was removed or changed). */
export async function forgetLiveTV(providers: IPTVProviderConfig[]) {
  const enabled = providers.filter((p) => p.enabled)
  await clearCache(providersKey(enabled))
}

/** For Settings: tries one provider and says what it found, in words. */
export async function testProvider(config: IPTVProviderConfig): Promise<string> {
  const controller = new AbortController()
  if (config.kind === 'xtream') {
    const client = new XtreamClient(config, planFor, { signal: controller.signal })
    const info = await client.accountInfo()
    const channels = await client.channels()
    const expires = info.expiresAt ? `, expires ${new Date(info.expiresAt).toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' })}` : ''
    return `Connected · ${channels.length.toLocaleString()} channels${expires}`
  }
  const { channels } = await loadChannels(config, controller.signal)
  return `Connected · ${channels.length.toLocaleString()} channels`
}
