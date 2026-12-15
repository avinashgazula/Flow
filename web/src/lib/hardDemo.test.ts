import { describe, expect, it } from 'vitest'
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

describe('sample data never replaces a library of your own', () => {
  it('reseeds only over the sample’s own titles', async () => {
    const { isSampleLibrary, seedDemo } = await import('./tmdb/demo')
    const { libraryStore } = await import('./store/library')
    const own = { key: 'movie:999999001', item: { type: 'movie', id: 999999001, title: 'Mine' }, watchedAt: 1 }
    libraryStore.set((l) => ({ ...l, progress: {}, watchlist: [], favourites: [], history: [own as never], watchedEpisodes: {} }))
    expect(isSampleLibrary(libraryStore.get())).toBe(false)
    seedDemo()
    expect(libraryStore.get().history.map((h) => h.key)).toEqual(['movie:999999001'])
    libraryStore.set((l) => ({ ...l, history: [] }))
    seedDemo()
    expect(libraryStore.get().watchlist.length).toBeGreaterThan(0)
    expect(isSampleLibrary(libraryStore.get())).toBe(true)
  })
})
