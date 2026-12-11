import { resolveAudioLanguages } from '../language'
import { queryClient } from '../queryClient'
import { q } from '../queries'
import { settingsStore, type Settings } from '../store/settings'
import { addonSources } from './addons'
import { browserCapabilities, type Capabilities } from './capabilities'
import { demoProviderId, demoSources } from './demo'
import { SourceError, withTimeout } from './http'
import { libraryOriginFor } from './lastSource'
import { dedupe, dedupeKey, orderedSources } from './rank'
import { normaliseSourceOrdering } from './sourceSettings'
import type { PlaybackRequest, Source } from './types'

export type { PlaybackRequest, Source, ExternalSubtitle, PlaybackEngine, SourceOrigin, Trickplay } from './types'
export { lastSourceFor, rememberSource } from './lastSource'
export { browserCapabilities } from './capabilities'

export interface ProviderResult {
  sources: Source[]
  /** Torrent-only results this provider returned: a browser can't play them without a debrid service. */
  torrents?: number
}

export interface Provider {
  id: string
  name: string
  kind: 'addon' | 'jellyfin' | 'emby' | 'plex' | 'webdav' | 'demo'
  search(request: PlaybackRequest, caps: Capabilities, signal: AbortSignal): Promise<ProviderResult>
}

export type ProviderState = { id: string; name: string; kind: Provider['kind'] } & (
  | { state: 'loading' }
  | { state: 'done'; count: number; torrents: number }
  | { state: 'failed'; error: string }
)

export interface SearchUpdate {
  /** Everything found so far, in the viewer's order (Settings → Sources), best first. */
  sources: Source[]
  /** How many sources the viewer's filters and result cap left out of `sources`. */
  hidden?: number
  providers: ProviderState[]
  /** Torrent-only results skipped, across every provider. */
  torrents: number
  finished: boolean
  /** Nothing was asked: Prefetch on Detail View is off, so the title page leaves the search to Play or the picker. */
  idle?: boolean
  /** Auto-Play Best Source is off: Play on the title page opens the picker instead of starting a source. */
  choose?: boolean
}

/** Every enabled add-on and server, plus the sample provider in sample-data mode. */
export function enabledProviders(settings: Settings = settingsStore.get()): Provider[] {
  const providers: Provider[] = []
  if (settings.demo) {
    providers.push({ id: demoProviderId, name: 'AIOStreams', kind: 'demo', search: async (r, caps, signal) => ({ sources: await demoSources(r, caps, signal) }) })
  }
  for (const server of settings.servers) {
    if (!server.enabled) continue
    providers.push({
      id: server.id,
      name: server.name,
      kind: server.kind,
      search: async (r, caps, signal) => {
        if (server.kind === 'plex') return { sources: await (await import('./plex')).plexSources(server, r, caps, signal) }
        return { sources: await (await import('./jellyfin')).jellyfinSources(server, r, caps, signal) }
      },
    })
  }
  for (const share of settings.webDAV ?? []) {
    if (!share.enabled) continue
    providers.push({ id: share.id, name: share.name, kind: 'webdav', search: async (r, caps, signal) => ({ sources: await (await import('./webdav')).webdavSources(share, r, caps, signal) }) })
  }
  for (const addon of settings.addons) {
    if (!addon.enabled) continue
    providers.push({ id: addon.url, name: addon.name, kind: 'addon', search: (r, caps, signal) => addonSources(addon, r, caps, signal) })
  }
  return providers
}

/** Fills in the IMDb id add-ons need when the caller didn't have it: the title page usually already
 *  loaded it, so this is normally a cache hit. */
async function withIMDb(request: PlaybackRequest): Promise<PlaybackRequest> {
  if (request.imdbId) return request
  try {
    const detail = await queryClient.ensureQueryData(q.detail(request.type, request.tmdbId))
    return detail.imdb ? { ...request, imdbId: detail.imdb } : request
  } catch {
    return request
  }
}

type SearchOptions = {
  signal?: AbortSignal
  onUpdate?: (update: SearchUpdate) => void
  providers?: Provider[]
  capabilities?: Capabilities
  timeoutMs?: number
  fresh?: boolean
}

const SEARCH_CACHE_TTL = 3 * 60_000
const searchCache = new Map<string, { at: number; update: SearchUpdate }>()
const inFlightSearches = new Map<string, {
  latest: SearchUpdate
  listeners: Set<(u: SearchUpdate) => void>
  addListener: (fn: (u: SearchUpdate) => void) => void
  releaseListener: (fn?: (u: SearchUpdate) => void) => void
  promise: Promise<SearchUpdate>
}>()

function searchCacheKey(request: PlaybackRequest, settings: Settings, libraryId?: string): string {
  return JSON.stringify([
    request.type,
    request.tmdbId,
    request.season,
    request.episode,
    request.imdbId,
    request.item.originalLanguage,
    libraryId,
    settings.demo,
    settings.sources,
    settings.servers,
    settings.addons,
    settings.webDAV,
    settings.preferredQuality,
    settings.preferHDR,
    settings.audioLanguages,
  ])
}

/** Clears cached source search results (useful on provider/settings changes). */
export function clearSourceSearchCache(): void {
  searchCache.clear()
}

/** Asks every provider at once, reporting each one's state and the ranked list as answers arrive. With Play From
 *  This Library Only on, a title opened from one of a server's libraries asks that server first, and everyone
 *  only if it has nothing for the title (FlowKit's SourcePickerView.gather). */
export async function searchSources(request: PlaybackRequest, options: SearchOptions = {}): Promise<SearchUpdate> {
  const settings = settingsStore.get()
  const providers = options.providers ?? enabledProviders(settings)
  const origin = settings.sources?.playFromLibraryOnly ? libraryOriginFor(request.type, request.tmdbId) : undefined
  const library = origin ? providers.find((p) => p.id === origin) : undefined
  const canCache = !options.providers && !options.capabilities && options.timeoutMs === undefined
  const cacheKey = canCache ? searchCacheKey(request, settings, library?.id) : undefined

  if (cacheKey && !options.fresh) {
    const cached = searchCache.get(cacheKey)
    if (cached && Date.now() - cached.at < SEARCH_CACHE_TTL) {
      options.signal?.throwIfAborted()
      options.onUpdate?.(cached.update)
      return cached.update
    }
    const existing = inFlightSearches.get(cacheKey)
    if (existing) {
      options.signal?.throwIfAborted()
      options.onUpdate?.(existing.latest)
      const listener = (u: SearchUpdate) => { if (!options.signal?.aborted) options.onUpdate?.(u) }
      existing.addListener(listener)
      try {
        return await existing.promise
      } finally {
        existing.releaseListener(listener)
      }
    }
  }

  if (cacheKey) {
    const listeners = new Set<(u: SearchUpdate) => void>()
    const controller = new AbortController()
    let graceTimer: ReturnType<typeof setTimeout> | undefined
    const addListener = (fn: (u: SearchUpdate) => void) => {
      if (graceTimer !== undefined) {
        clearTimeout(graceTimer)
        graceTimer = undefined
      }
      listeners.add(fn)
    }
    const releaseListener = (fn?: (u: SearchUpdate) => void) => {
      if (fn) listeners.delete(fn)
      if (listeners.size === 0 && graceTimer === undefined) {
        // Keep the search alive briefly across Detail -> Watch navigation so Play joins the active search instead of restarting.
        graceTimer = setTimeout(() => {
          graceTimer = undefined
          if (listeners.size === 0) controller.abort()
        }, 4000)
      }
    }
    if (options.onUpdate) addListener(options.onUpdate)
    const entry = {
      latest: { sources: [], providers: [], torrents: 0, finished: false } as SearchUpdate,
      listeners,
      addListener,
      releaseListener,
      promise: Promise.resolve({ sources: [], providers: [], torrents: 0, finished: false } as SearchUpdate),
    }
    entry.promise = searchAmong(request, {
      ...options,
      signal: controller.signal,
      providers,
      onUpdate: (u) => {
        entry.latest = u
        for (const fn of listeners) fn(u)
      },
    }, library).then((final) => {
      if (final.sources.length > 0 && final.providers.every((p) => p.state === 'done')) {
        for (const [k, v] of searchCache) if (Date.now() - v.at >= SEARCH_CACHE_TTL) searchCache.delete(k)
        searchCache.set(cacheKey, { at: Date.now(), update: final })
      }
      return final
    }).finally(() => {
      if (graceTimer !== undefined) clearTimeout(graceTimer)
      if (inFlightSearches.get(cacheKey) === entry) inFlightSearches.delete(cacheKey)
    })
    inFlightSearches.set(cacheKey, entry)
    const onAbort = () => releaseListener(options.onUpdate)
    options.signal?.addEventListener('abort', onAbort, { once: true })
    try {
      options.signal?.throwIfAborted()
      return await entry.promise
    } finally {
      options.signal?.removeEventListener('abort', onAbort)
      releaseListener(options.onUpdate)
    }
  }

  return searchAmong(request, { ...options, providers }, library)
}

async function searchAmong(request: PlaybackRequest, options: SearchOptions & { providers: Provider[] }, library?: Provider): Promise<SearchUpdate> {
  const settings = settingsStore.get()
  const providers = options.providers
  const caps = options.capabilities ?? browserCapabilities()
  const ordering = normaliseSourceOrdering(settings.sources)
  const prefs = { preferredQuality: settings.preferredQuality, preferHDR: settings.preferHDR, preferPlayableAudio: ordering.preferPlayableAudio, kind: request.type, audioLanguage: resolveAudioLanguages(settings.audioLanguages, request.item.originalLanguage)[0] }
  const arrangement = { ordering, providers: providers.map((p) => ({ id: p.id, kind: p.kind })) }
  const states = new Map<string, ProviderState>()
  // Everything found, unfiltered: a provider that answers later can lift a source the cap had cut.
  let all: Source[] = []
  let found: Source[] = []
  let hidden = 0
  let torrents = 0
  const snapshot = (finished: boolean): SearchUpdate => ({ sources: found, hidden, providers: [...states.values()], torrents, finished })

  async function ask(batch: Provider[]) {
    if (!batch.length) return
    options.signal?.throwIfAborted()
    for (const p of batch) states.set(p.id, { id: p.id, name: p.name, kind: p.kind, state: 'loading' })
    options.onUpdate?.(snapshot(false))
    const addonRequest = batch.some((p) => p.kind === 'addon') ? withIMDb(request) : undefined
    await Promise.all(batch.map(async (provider) => {
      // Server and WebDAV requests can start while add-ons wait for TMDb's IMDb ID.
      const full = provider.kind === 'addon' && addonRequest ? await addonRequest : request
      if (options.signal?.aborted) return
      const { signal, done, timedOut } = withTimeout(options.signal, options.timeoutMs ?? ordering.timeoutSeconds * 1000)
      try {
        const result = await provider.search(full, caps, signal)
        if (options.signal?.aborted) return
        torrents += result.torrents ?? 0
        all = dedupe([...all, ...result.sources])
        ;({ sources: found, hidden } = orderedSources(all, prefs, caps, arrangement))
        states.set(provider.id, { id: provider.id, name: provider.name, kind: provider.kind, state: 'done', count: result.sources.length, torrents: result.torrents ?? 0 })
      } catch (error) {
        if (options.signal?.aborted) return
        const message = timedOut() ? 'Didn’t answer in time.' : error instanceof SourceError ? error.message : 'Something went wrong. Try again.'
        states.set(provider.id, { id: provider.id, name: provider.name, kind: provider.kind, state: 'failed', error: message })
      } finally {
        done()
      }
      options.onUpdate?.(snapshot(false))
    }))
  }
  if (library) {
    await ask([library])
    if (!found.length) await ask(providers.filter((provider) => provider !== library))
  } else {
    await ask(providers)
  }
  options.signal?.throwIfAborted()
  const final = snapshot(true)
  options.onUpdate?.(final)
  return final
}

/** Every enabled add-on and server, asked at once. Each provider's results are passed to
 *  `onResults` as they arrive, so the picker fills in instead of waiting for the slowest one.
 *  Resolves with everything found, ranked best first. */
export async function findSources(request: PlaybackRequest, options: { signal?: AbortSignal; onResults?: (sources: Source[], provider: string) => void } = {}): Promise<Source[]> {
  const reported = new Set<string>()
  const emitted = new Set<string>()
  const result = await searchSources(request, {
    signal: options.signal,
    onUpdate: (update) => {
      for (const p of update.providers) {
        if (p.state === 'loading' || reported.has(p.id)) continue
        reported.add(p.id)
        // Only this provider's sources that weren't already listed by another one.
        const fresh = update.sources.filter((s) => (s.providerId ?? s.provider) === p.id && !emitted.has(dedupeKey(s)))
        fresh.forEach((s) => emitted.add(dedupeKey(s)))
        options.onResults?.(fresh, p.name)
      }
    },
  })
  return result.sources
}
