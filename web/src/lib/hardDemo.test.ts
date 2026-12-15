import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { parseM3U } from './livetv/m3u'
import { groupsIn } from '../features/livetv/logic'
import { hardChannels, hardDelay, roughen } from './hardDemo'

describe('hard sample data', () => {
  it('leaves every other record without pictures and records one play twice', () => {
    const r = (key: string, watchedAt?: number) => ({ key, watchedAt, item: { poster: '/p.jpg', backdrop: '/b.jpg' } })
    const rough = roughen({ history: [r('a', 1e6), r('b', 2e5)], watchlist: [r('c'), r('d')], progress: { e: r('e'), f: r('f') } })
    expect(rough.history.map((h) => h.key)).toEqual(['a', 'a', 'b'])
    expect(rough.history[0]!.item.poster).toBeUndefined()
    expect(rough.history[2]!.item.poster).toBe('/p.jpg')
    expect(rough.watchlist.map((w) => w.item.poster)).toEqual(['/p.jpg', undefined])
    expect(rough.progress.e!.item.backdrop).toBeUndefined()
  })

  it('makes a playlist as large and as untidy as a public one', () => {
    const playlist = parseM3U(['#EXTM3U', ...hardChannels(['https://example.com/a.m3u8'])].join('\n'), 'p')
    expect(playlist.channels.length).toBe(10_000)
    const languages = new Set(playlist.channels.flatMap((c) => c.languages ?? []))
    expect(languages.size).toBeGreaterThan(100)
    const groups = new Set(playlist.channels.flatMap(groupsIn))
    expect(groups).not.toContain('Undefined')
    expect(groups).toContain('Uncategorised')
  })

  it('waits as long for the same request every time', () => {
    expect(hardDelay('/movie/1')).toBe(hardDelay('/movie/1'))
    expect(hardDelay('/movie/1')).toBeGreaterThanOrEqual(300)
  })
})

describe('sample data never touches your own library', () => {
  // A library of the person's own that shares an ID with a sample title (Dune: Part Two), in each list on its own.
  const mine = { key: 'movie:693134', item: { type: 'movie', id: 693134, title: 'Dune: Part Two' } }
  const shapes = {
    watchlist: { watchlist: [{ ...mine, addedAt: 1 }] },
    history: { history: [{ ...mine, watchedAt: 1 }] },
    favourites: { favourites: [{ ...mine, addedAt: 1 }] },
  }
  const own = (shape: object) => JSON.stringify({ progress: {}, watchlist: [], favourites: [], history: [], watchedEpisodes: {}, ...shape })

  function memoryStorage() {
    const data = new Map<string, string>()
    return {
      getItem: (k: string) => data.get(k) ?? null,
      setItem: (k: string, v: string) => void data.set(k, String(v)),
      removeItem: (k: string) => void data.delete(k),
      clear: () => data.clear(),
    }
  }
  let localStorage: ReturnType<typeof memoryStorage>

  /** A page load: fresh modules over what storage holds, with this address. */
  async function load(search: string) {
    vi.resetModules()
    vi.stubGlobal('location', { search })
    const settings = await import('./store/settings')
    const { libraryStore } = await import('./store/library')
    const demo = await import('./tmdb/demo')
    if (settings.settingsStore.get().demo && (search.includes('demo=hard') || libraryStore.get().watchlist.length === 0)) demo.seedDemo()
    await Promise.resolve()
    return { settingsStore: settings.settingsStore, libraryStore }
  }

  beforeEach(() => {
    localStorage = memoryStorage()
    vi.stubGlobal('localStorage', localStorage)
    vi.stubGlobal('sessionStorage', memoryStorage())
  })
  afterEach(() => vi.unstubAllGlobals())

  for (const [name, shape] of Object.entries(shapes)) {
    it(`keeps a ${name}-only library through ?demo, ?demo=hard, a reload and leaving the sample`, async () => {
      localStorage.setItem('flow.library.v1', own(shape))
      const first = await load('?demo')
      expect(first.libraryStore.get().watchlist.length).toBeGreaterThan(1)
      await Promise.resolve()
      expect(localStorage.getItem('flow.library.v1')).toBe(own(shape))
      await load('?demo=hard')
      await load('')
      await Promise.resolve()
      expect(localStorage.getItem('flow.library.v1')).toBe(own(shape))
      const { leaveSample } = await import('./store/leaveSample')
      leaveSample()
      const back = (await import('./store/library')).libraryStore.get()
      expect(JSON.stringify({ watchlist: back.watchlist, history: back.history, favourites: back.favourites })).toBe(
        JSON.stringify({ watchlist: [], history: [], favourites: [], ...shape }),
      )
      expect(localStorage.getItem('flow.sample.library.v1')).toBeNull()
      expect(localStorage.getItem('flow.library.v1')).toBe(own(shape))
    })
  }

  it('records what you watch during the sample in the sample, not your library', async () => {
    localStorage.setItem('flow.library.v1', own(shapes.history))
    const { libraryStore } = await load('?demo')
    libraryStore.set((l) => ({ history: [{ ...mine, key: 'movie:1', item: { ...mine.item, id: 1 }, watchedAt: 2 } as never, ...l.history] }))
    await Promise.resolve()
    expect(localStorage.getItem('flow.library.v1')).toBe(own(shapes.history))
  })

  it('never seeds while sample data is off', async () => {
    localStorage.setItem('flow.library.v1', own(shapes.watchlist))
    await load('')
    ;(await import('./tmdb/demo')).seedDemo()
    await Promise.resolve()
    expect(localStorage.getItem('flow.library.v1')).toBe(own(shapes.watchlist))
  })
})
