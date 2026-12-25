import { useSyncExternalStore } from 'react'
import { learn, planFor } from './access'
import { fingerprint, isFresh, readCache, writeCache, clearCache } from './cache'
import { isEmptyEPG, mergeEPG } from './epg'
import { keepSavedChannels } from './favourites'
import type { GuideRequest, GuideResponse } from './epg.worker'
import { loadLanguageTable, needsTable, withLanguages } from './languages'
import { parseM3U } from './m3u'
import { looksLikeW3U, parseW3U } from './w3u'
import { fetchPlanned, LiveTVError } from './net'
import { emptyEPG, type Channel, type EPG, type IPTVProviderConfig } from './types'
import { withSignIn } from './signIn'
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
  const text = await fetched.response.text()
  const playlist = looksLikeW3U(text)
    ? parseW3U(text, config.id, { defaultUserAgent: config.userAgent })
    : parseM3U(text, config.id, { defaultUserAgent: config.userAgent, baseURL: config.url })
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
 *  is set or the refresh time has passed. */
export async function loadLiveTV(providers: IPTVProviderConfig[], { refreshHours, force = false }: LoadOptions): Promise<void> {
  const enabled = providers.filter((p) => p.enabled)
  const key = providersKey(enabled)
  if (!force && key === loadedKey && state.status === 'ready' && state.loadedAt !== undefined && isFresh(state.loadedAt, refreshHours, Date.now(), !isEmptyEPG(state.epg))) return
  running?.abort()
  const controller = new AbortController()
  running = controller
  const { signal } = controller
  const sameProviders = key === loadedKey
  loadedKey = key

  if (enabled.length === 0) {
    publish({ ...idle, status: 'ready', loadedAt: Date.now() })
    return
  }

  // What was kept paints at once. If it is new enough that is all there is to do.
  const cached = force ? undefined : await readCache(key)
  if (signal.aborted) return
  if (cached) {
    keepSavedChannels(cached.channels)
    publish({ status: 'ready', channels: cached.channels, epg: cached.epg, error: undefined, guideError: undefined, loadedAt: cached.at, refreshing: false })
    if (isFresh(cached.at, refreshHours, Date.now(), !isEmptyEPG(cached.epg))) {
      // Channels kept from before languages were looked up get them now, and are kept with them.
      const named = await addLanguages(cached.channels, signal)
      if (signal.aborted || named === cached.channels) return
      publish({ channels: named })
      void writeCache(key, { ...cached, channels: named })
      return
    }
  }
  // A refresh of what is on screen keeps it there; a first load shows the loading state.
  if (!cached && !(sameProviders && state.channels.length)) publish({ status: 'loading', channels: [], epg: emptyEPG(), error: undefined, guideError: undefined, loadedAt: undefined })
  publish({ refreshing: true })

  const settled = await Promise.allSettled(enabled.map(async (p) => ({ config: p, ...(await loadChannels(p, signal)) })))
  if (signal.aborted) return
  const loaded = settled.flatMap((r) => (r.status === 'fulfilled' ? [r.value] : []))
  const errors = settled.flatMap((r) => (r.status === 'rejected' ? [r.reason instanceof Error ? r.reason.message : 'Couldn’t load the channels.'] : []))
  const channels = loaded.flatMap((l) => l.channels).sort(byNumberThenName)
  // A refresh that finds nothing (offline, a provider down) doesn't wipe the list the viewer is looking at.
  if (channels.length === 0 && state.channels.length > 0) {
    publish({ status: 'ready', error: errors[0], refreshing: false })
    return
  }
  keepSavedChannels(channels)
  publish({ status: 'ready', channels, error: errors[0], guideError: undefined })

  // Languages come on their own time, so neither the channels nor the guide nor what is kept waits for them.
  const listed = channels
  // Set once the guide is kept, so languages that come later are kept with it.
  let cacheable: { at: number; epg: EPG } | undefined
  void addLanguages(listed, signal).then((named) => {
    // Only for the list still on screen: a newer load, or a refresh that found another list, has the say.
    if (signal.aborted || named === listed || state.channels !== listed) return
    publish({ channels: named })
    if (cacheable) void writeCache(key, { at: cacheable.at, channels: named, epg: cacheable.epg })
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
  const at = Date.now()
  // A failed download is empty, and showing that over a good guide would hide it until the next refresh.
  const keepOld = isEmptyEPG(epg) && guideErrors.length > 0 && !isEmptyEPG(state.epg)
  publish({ epg: keepOld ? state.epg : epg, guideError: guideErrors[0], loadedAt: at, refreshing: false })
  if (channels.length > 0 && guideErrors.length === 0) {
    cacheable = { at, epg }
    // Languages that came first are kept with the channels.
    void writeCache(key, { at, channels: state.channels === listed || state.channels.length === 0 ? channels : state.channels, epg })
  }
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
