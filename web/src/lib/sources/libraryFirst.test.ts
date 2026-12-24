import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { settingsStore } from '../store/settings'
import { fixedCapabilities } from './capabilities'
import { clearSourceSearchCache, searchSources, type Provider, type SearchUpdate } from './index'
import { libraryOriginFor, rememberLibraryOrigin } from './lastSource'
import type { PlaybackRequest, Source } from './types'

const caps = fixedCapabilities({})
const dune: PlaybackRequest = { type: 'movie', tmdbId: 693134, item: { type: 'movie', id: 693134, title: 'Dune: Part Two', year: 2024, overview: '', genres: [] } }
const src = (id: string, provider: string, origin: Source['origin']): Source => ({ id, origin, provider, providerId: provider, title: id, url: `https://x.test/${id}.mp4`, engine: 'native', resolution: '1080p' })
const provider = (id: string, kind: Provider['kind'], sources: Source[]) => {
  const p = {
    id,
    name: id,
    kind,
    asked: 0,
    search: async () => {
      p.asked++
      return { sources }
    },
  }
  return p
}

/** sessionStorage for the test, since the origin is kept per visit. */
function stubStorage() {
  const data = new Map<string, string>()
  vi.stubGlobal('sessionStorage', { getItem: (k: string) => data.get(k) ?? null, setItem: (k: string, v: string) => void data.set(k, v), removeItem: (k: string) => void data.delete(k) })
}

beforeEach(() => {
  stubStorage()
  settingsStore.set({ sources: undefined })
})
afterEach(() => vi.unstubAllGlobals())

describe('Play From This Library Only', () => {
  it('remembers which server a title was opened from, for the visit', () => {
    expect(libraryOriginFor('movie', 1)).toBeUndefined()
    rememberLibraryOrigin('movie', 1, 'jf')
    rememberLibraryOrigin('show', 1, 'plex')
    expect(libraryOriginFor('movie', 1)).toBe('jf')
    expect(libraryOriginFor('show', 1)).toBe('plex')
    rememberLibraryOrigin('movie', 1, 'plex')
    expect(libraryOriginFor('movie', 1)).toBe('plex')
  })

  it('keeps the most recent forty', () => {
    for (let i = 0; i < 45; i++) rememberLibraryOrigin('movie', i, 'jf')
    expect(libraryOriginFor('movie', 0)).toBeUndefined()
    expect(libraryOriginFor('movie', 44)).toBe('jf')
  })

  it('asks only that server when it has the title, and nobody else', async () => {
    settingsStore.set({ sources: { playFromLibraryOnly: true } as never })
    rememberLibraryOrigin('movie', dune.tmdbId, 'jf')
    const jf = provider('jf', 'jellyfin', [src('a', 'jf', 'jellyfin')])
    const aio = provider('aio', 'addon', [src('b', 'aio', 'addon')])
    const seen: SearchUpdate[] = []
    const result = await searchSources(dune, { capabilities: caps, providers: [jf, aio], onUpdate: (u) => seen.push(u) })
    expect(result.sources.map((s) => s.id)).toEqual(['a'])
    expect(aio.asked).toBe(0)
    expect(result.finished).toBe(true)
    // Nothing said it was finished before the answer was in.
    expect(seen.slice(0, -1).every((u) => !u.finished)).toBe(true)
  })

  it('searches everything as usual when that server has nothing for the title', async () => {
    settingsStore.set({ sources: { playFromLibraryOnly: true } as never })
    rememberLibraryOrigin('movie', dune.tmdbId, 'jf')
    const jf = provider('jf', 'jellyfin', [])
    const aio = provider('aio', 'addon', [src('b', 'aio', 'addon')])
    const result = await searchSources(dune, { capabilities: caps, providers: [jf, aio] })
    expect(result.sources.map((s) => s.id)).toEqual(['b'])
    expect(jf.asked).toBe(1)
    expect(aio.asked).toBe(1)
  })

  it('changes nothing with the setting off, or for a title opened anywhere else', async () => {
    rememberLibraryOrigin('movie', dune.tmdbId, 'jf')
    const jf = provider('jf', 'jellyfin', [src('a', 'jf', 'jellyfin')])
    const aio = provider('aio', 'addon', [src('b', 'aio', 'addon')])
    expect((await searchSources(dune, { capabilities: caps, providers: [jf, aio] })).sources).toHaveLength(2)
    settingsStore.set({ sources: { playFromLibraryOnly: true } as never })
    const other: PlaybackRequest = { ...dune, tmdbId: 5, item: { ...dune.item, id: 5 } }
    expect((await searchSources(other, { capabilities: caps, providers: [jf, aio] })).sources).toHaveLength(2)
  })
})

/** With its IMDb id, which is what an add-on is asked for. */
const known: PlaybackRequest = { ...dune, imdbId: 'tt15239678' }

describe('searchSources cache and in-flight deduplication', () => {
  afterEach(() => {
    clearSourceSearchCache()
    vi.unstubAllGlobals()
    settingsStore.set({ sources: undefined, addons: [] })
  })

  it('coalesces concurrent searches, caches finished results, and supports fresh refresh', async () => {
    clearSourceSearchCache()
    settingsStore.set({ servers: [], addons: [{ url: 'https://addon.test/manifest.json', name: 'Test', enabled: true }], webDAV: [] } as never)
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify({ streams: [{ name: 'Test 1080p', url: 'https://files.test/a.mp4', behaviorHints: { filename: 'Dune.1080p.WEB-DL.AAC.H264.mp4' } }] }))))
    const updatesA: SearchUpdate[] = []
    const updatesB: SearchUpdate[] = []
    const [first, second] = await Promise.all([
      searchSources(known, { onUpdate: (u) => updatesA.push(u) }),
      searchSources(known, { onUpdate: (u) => updatesB.push(u) }),
    ])
    expect(first.finished).toBe(true)
    expect(second.finished).toBe(true)
    expect(first.sources.length).toBeGreaterThan(0)
    expect(second.sources).toEqual(first.sources)
    expect(updatesB.length).toBeGreaterThan(0)

    const updatesC: SearchUpdate[] = []
    const cached = await searchSources(known, { onUpdate: (u) => updatesC.push(u) })
    expect(cached.sources).toEqual(first.sources)
    expect(updatesC).toHaveLength(1)

    const refreshed = await searchSources(known, { fresh: true })
    expect(refreshed.finished).toBe(true)
    expect(refreshed.sources).toEqual(first.sources)

    const controller = new AbortController()
    controller.abort()
    await expect(searchSources(known, { signal: controller.signal })).rejects.toThrow()
  })

  it('aborts in-flight search cleanly when the caller cancels', async () => {
    clearSourceSearchCache()
    settingsStore.set({ servers: [], addons: [{ url: 'https://addon.test/manifest.json', name: 'Test', enabled: true }], webDAV: [] } as never)
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify({ streams: [{ name: 'Test 1080p', url: 'https://files.test/a.mp4', behaviorHints: { filename: 'Dune.1080p.WEB-DL.AAC.H264.mp4' } }] }))))
    const controller = new AbortController()
    const promise = searchSources({ ...dune, tmdbId: 1396 }, { signal: controller.signal })
    controller.abort()
    await promise.catch(() => undefined)
  })
})
