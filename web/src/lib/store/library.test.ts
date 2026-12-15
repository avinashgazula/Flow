import { beforeEach, describe, expect, it } from 'vitest'
import { library, libraryStore, mediaKey, oneViewing, watchedFraction, withoutRepeats, type HistoryEntry } from './library'
import { settingsStore } from './settings'
import { titleLibrary } from './titleLibrary'
import type { MediaItem } from '../tmdb/types'

const film: MediaItem = { type: 'movie', id: 155, title: 'The Dark Knight', overview: '', genres: [] }
const show: MediaItem = { type: 'show', id: 1396, title: 'Breaking Bad', overview: '', genres: [] }

describe('Library', () => {
  beforeEach(() => libraryStore.set({ progress: {}, watchlist: [], favourites: [], history: [], watchedEpisodes: {}, ratings: {}, rewatches: {}, shuffled: {} }))

  it('ignores the first half minute, so opening a film by mistake doesn’t start it', () => {
    library.saveProgress(film, 12, 9000)
    expect(libraryStore.get().progress).toEqual({})
  })

  it('remembers where playback is', () => {
    library.saveProgress(film, 600, 9000)
    expect(libraryStore.get().progress[mediaKey('movie', 155)]?.position).toBe(600)
  })

  it('moves a title past the credits threshold to History', () => {
    library.saveProgress(film, 600, 9000)
    library.saveProgress(film, 8500, 9000)
    expect(libraryStore.get().progress).toEqual({})
    expect(libraryStore.get().history[0]?.key).toBe('movie:155')
  })

  it('adds a title to History once while the end credits play, however often the player saves its place', () => {
    library.saveProgress(film, 600, 9000)
    for (const position of [8200, 8210, 8220, 8230]) library.saveProgress(film, position, 9000)
    library.markWatched(film)
    expect(libraryStore.get().history.map((h) => h.key)).toEqual(['movie:155'])
  })

  it('keeps one play of each viewing, and plays of the same title or episode on other days', () => {
    const at = Date.parse('2026-12-10T00:00:00Z')
    const play = (item: MediaItem, offset: number, episode?: HistoryEntry['episode']): HistoryEntry => ({ key: mediaKey(item.type, item.id), item, ...(episode ? { episode } : {}), watchedAt: at + offset })
    const e1 = { season: 1, episode: 1 }
    const history = [
      play(show, 20_000, e1),
      play(show, 10_000, { season: 1, episode: 2 }),
      play(show, 10_000, e1),
      play(film, 10_000),
      play(show, 0, e1),
      play(film, 0),
      play(film, -oneViewing - 1),
    ]
    expect(withoutRepeats(history)).toEqual([history[1], history[4], history[5], history[6]])
    const once = [history[1]!, history[6]!]
    expect(withoutRepeats(once)).toBe(once)
  })

  it('tidies repeats that a sync brings in', async () => {
    const at = Date.now() - 86_400_000
    libraryStore.set({ history: [10_000, 0].map((offset) => ({ key: 'movie:155', item: film, watchedAt: at + offset })) })
    await Promise.resolve()
    expect(libraryStore.get().history.map((h) => h.watchedAt)).toEqual([at])
  })

  it('counts a title as watched at Mark Watched At, 90 percent unless set', () => {
    expect(watchedFraction(undefined)).toBe(0.9)
    expect(watchedFraction(95)).toBe(0.95)
    expect(watchedFraction(70)).toBe(0.9)
    settingsStore.set({ watchedThresholdPercent: 95 })
    library.saveProgress(film, 8500, 9000)
    expect(libraryStore.get().history).toEqual([])
    expect(libraryStore.get().progress[mediaKey('movie', 155)]?.position).toBe(8500)
    settingsStore.set({ watchedThresholdPercent: 80 })
    library.saveProgress(film, 7300, 9000)
    expect(libraryStore.get().history[0]?.key).toBe('movie:155')
    settingsStore.set({ watchedThresholdPercent: undefined })
  })

  it('marks a finished episode watched', () => {
    library.saveProgress(show, 2700, 2820, { season: 3, episode: 7 })
    expect(libraryStore.get().watchedEpisodes['show:1396:s3e7']).toBeTypeOf('number')
  })

  it('toggles the watchlist', () => {
    library.toggleWatchlist(film)
    expect(libraryStore.get().watchlist.map((e) => e.key)).toEqual(['movie:155'])
    library.toggleWatchlist(film)
    expect(libraryStore.get().watchlist).toEqual([])
  })

  it('resets progress without touching what was watched, and clears the watchlist without touching favourites', () => {
    library.saveProgress(film, 600, 9000)
    library.markWatched(show, { season: 1, episode: 1 })
    library.toggleWatchlist(film)
    library.toggleFavourite(film)
    library.resetProgress()
    expect(libraryStore.get().progress).toEqual({})
    expect(libraryStore.get().history).toHaveLength(1)
    library.clearWatchlist()
    expect(libraryStore.get().watchlist).toEqual([])
    expect(libraryStore.get().favourites).toHaveLength(1)
  })

  it('marks a season watched in one change, once for each episode not already watched', () => {
    library.markWatched(show, { season: 1, episode: 1 })
    titleLibrary.markEpisodesWatched(show, [{ season: 1, episode: 1 }, { season: 1, episode: 2 }, { season: 1, episode: 3 }])
    const l = libraryStore.get()
    expect(Object.keys(l.watchedEpisodes).sort()).toEqual(['show:1396:s1e1', 'show:1396:s1e2', 'show:1396:s1e3'])
    expect(l.history.length).toBe(3)
  })

  it('takes an episode back out of what is watched, and a film', () => {
    titleLibrary.markEpisodesWatched(show, [{ season: 1, episode: 1 }, { season: 1, episode: 2 }])
    library.markWatched(film)
    titleLibrary.markUnwatched(show, [{ season: 1, episode: 1 }])
    titleLibrary.markUnwatched(film)
    const l = libraryStore.get()
    expect(Object.keys(l.watchedEpisodes)).toEqual(['show:1396:s1e2'])
    expect(l.history.map((h) => h.key)).toEqual(['show:1396'])
  })

  it('keeps a score, and clears it', () => {
    titleLibrary.rate(film, 7)
    expect(libraryStore.get().ratings?.['movie:155']).toBe(7)
    titleLibrary.rate(film, 40)
    expect(libraryStore.get().ratings?.['movie:155']).toBe(10)
    titleLibrary.rate(film, null)
    expect(libraryStore.get().ratings).toEqual({})
  })

  it('moves a rewatch on as episodes are watched again, and leaves earlier plays alone when one is unticked', () => {
    titleLibrary.markEpisodesWatched(show, [{ season: 1, episode: 1 }, { season: 1, episode: 2 }])
    titleLibrary.startRewatch(show)
    expect(libraryStore.get().rewatches?.['show:1396']?.watched).toEqual([])
    library.markWatched(show, { season: 1, episode: 1 })
    titleLibrary.markEpisodesWatched(show, [{ season: 1, episode: 2 }])
    expect(libraryStore.get().rewatches?.['show:1396']?.watched).toEqual(['s1e1', 's1e2'])
    const history = libraryStore.get().history.length
    titleLibrary.markUnwatched(show, [{ season: 1, episode: 2 }])
    expect(libraryStore.get().rewatches?.['show:1396']?.watched).toEqual(['s1e1'])
    expect(libraryStore.get().history.length).toBe(history)
    expect(libraryStore.get().watchedEpisodes['show:1396:s1e2']).toBeTypeOf('number')
    titleLibrary.endRewatch(show)
    expect(libraryStore.get().rewatches).toEqual({})
  })
})
