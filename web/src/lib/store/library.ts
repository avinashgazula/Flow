import type { MediaItem, MediaType } from '../tmdb/types'
import { createStore, useStore } from './createStore'
import { followSample } from './sampleScope'
import { settingsStore } from './settings'

export const mediaKey = (type: MediaType, id: number) => `${type}:${id}`

export interface EpisodeRef {
  season: number
  episode: number
}

export interface Progress {
  key: string
  item: MediaItem
  episode?: EpisodeRef & { name?: string; still?: string }
  position: number
  duration: number
  updatedAt: number
}

export interface HistoryEntry {
  key: string
  item: MediaItem
  episode?: EpisodeRef
  watchedAt: number
  /** How long the play was, in whole minutes, when the player knew (Stats adds these up). Older entries have none, and
   *  Stats takes the title's typical runtime from TMDB instead. */
  runtime?: number
}

export interface ListEntry {
  key: string
  item: MediaItem
  addedAt: number
}

export interface Library {
  progress: Record<string, Progress>
  watchlist: ListEntry[]
  favourites: ListEntry[]
  history: HistoryEntry[]
  /** Episodes marked watched, as "show:1396:s3e7". */
  watchedEpisodes: Record<string, number>
  /** The viewer's own 1 to 10 score for a title, by key. Two points a star. */
  ratings?: Record<string, number>
  /** A rewatch in progress, by show key: Next Up follows it, and the episodes ticked are the ones seen again. */
  rewatches?: Record<string, Rewatch>
  /** Episodes Shuffle has already picked in this round, by show key, as "s3e7". */
  shuffled?: Record<string, string[]>
  /** When a title was taken out of Continue Watching, by key: it stays out until it is watched again. */
  hidden?: Record<string, number>
  /** The order the viewer arranged the watchlist in (Library, Watchlist, Custom), as keys. Kept beside the list and laid
   *  over it, as the apps' watchlist order: titles added since come after. */
  watchlistOrder?: string[]
}

/** As FlowKit's Rewatch: when it began and which episodes have been watched again since. */
export interface Rewatch {
  startedAt: number
  watched: string[]
}

const empty: Library = { progress: {}, watchlist: [], favourites: [], history: [], watchedEpisodes: {}, ratings: {}, rewatches: {}, shuffled: {} }

export const libraryStore = createStore<Library>('library', empty)
followSample(libraryStore)
export const useLibrary = <S,>(selector: (l: Library) => S) => useStore(libraryStore, selector)

/** Below this a title hasn't really been started; above the credits threshold it's finished. */
const startedAfter = 30

/** The share of a title that counts it as watched: Settings' Mark Watched At (80, 85, 90 or 95 percent), 90 as in the apps. */
export const watchedChoices = [80, 85, 90, 95] as const
export const watchedFraction = (percent: number | undefined): number => (watchedChoices.includes(percent as 90) ? (percent as number) : 90) / 100

/** Plays of one title or episode this close together are one viewing. The player saves its place every few seconds,
 *  and every save past Mark Watched At, through the end credits, used to add the title to History again. */
export const oneViewing = 3 * 60 * 60_000

const playOf = (e: Pick<HistoryEntry, 'key' | 'episode'>) => `${e.key}|${e.episode ? `${e.episode.season}x${e.episode.episode}` : ''}`

/** History with each viewing once: a play within `oneViewing` after an earlier play of the same title or episode is
 *  left out. The same array comes back when there is nothing to leave out. */
export function withoutRepeats(history: HistoryEntry[]): HistoryEntry[] {
  const last = new Map<string, number>()
  const repeats = new Set<HistoryEntry>()
  for (const e of [...history].sort((a, b) => a.watchedAt - b.watchedAt)) {
    const id = playOf(e)
    const before = last.get(id)
    if (before !== undefined && e.watchedAt - before < oneViewing) repeats.add(e)
    else last.set(id, e.watchedAt)
  }
  return repeats.size ? history.filter((e) => !repeats.has(e)) : history
}

// History saved before that was fixed is tidied as it loads, and whenever a sync brings repeats in. It waits for the
// change in hand to finish, so a sync sees the tidy as a change of its own and passes the removals on.
const tidy = () => {
  const history = libraryStore.get().history
  const kept = withoutRepeats(history)
  if (kept !== history) libraryStore.set({ history: kept })
}
tidy()
libraryStore.subscribe(() => queueMicrotask(tidy))

export const library = {
  toggleWatchlist(item: MediaItem) {
    const key = mediaKey(item.type, item.id)
    libraryStore.set((l) => ({
      watchlist: l.watchlist.some((e) => e.key === key)
        ? l.watchlist.filter((e) => e.key !== key)
        : [{ key, item: slim(item), addedAt: Date.now() }, ...l.watchlist],
    }))
  },
  toggleFavourite(item: MediaItem) {
    const key = mediaKey(item.type, item.id)
    libraryStore.set((l) => ({
      favourites: l.favourites.some((e) => e.key === key)
        ? l.favourites.filter((e) => e.key !== key)
        : [{ key, item: slim(item), addedAt: Date.now() }, ...l.favourites],
    }))
  },
  /** Records where playback is. Finishing moves the title to History and clears its progress. */
  saveProgress(item: MediaItem, position: number, duration: number, episode?: Progress['episode']) {
    if (!Number.isFinite(duration) || duration <= 0 || position < startedAfter) return
    const key = mediaKey(item.type, item.id)
    if (position / duration >= watchedFraction(settingsStore.get().watchedThresholdPercent)) {
      library.markWatched(item, episode, minutesOf(duration))
      return
    }
    libraryStore.set((l) => ({
      progress: { ...l.progress, [key]: { key, item: slim(item), episode, position, duration, updatedAt: Date.now() } },
    }))
  },
  markWatched(item: MediaItem, episode?: EpisodeRef, runtime?: number) {
    const key = mediaKey(item.type, item.id)
    libraryStore.set((l) => {
      const progress = { ...l.progress }
      delete progress[key]
      const watchedEpisodes = episode ? { ...l.watchedEpisodes, [episodeKey(item.id, episode)]: Date.now() } : l.watchedEpisodes
      const now = Date.now()
      const seen = l.history.some((h) => playOf(h) === playOf({ key, episode }) && now - h.watchedAt < oneViewing)
      return {
        progress,
        watchedEpisodes,
        history: seen ? l.history : [{ key, item: slim(item), episode, watchedAt: now, ...(runtime ? { runtime } : {}) }, ...l.history].slice(0, 500),
        // Watching an episode during a rewatch moves the rewatch on, as the apps' advanceRewatch.
        ...(episode ? { rewatches: advanceRewatch(l.rewatches, key, episode) } : {}),
      }
    })
  },
  /** Takes a title out of Continue Watching for good: its place goes, and its next episode isn't offered until it is
   *  watched again. */
  hideFromContinue(key: string) {
    libraryStore.set((l) => {
      const progress = { ...l.progress }
      delete progress[key]
      return { progress, hidden: { ...l.hidden, [key]: Date.now() } }
    })
  },
  clearHistory() {
    libraryStore.set({ history: [], watchedEpisodes: {} })
  },
  /** Forgets every resume point, so Continue Watching empties. Watched titles and the watchlist stay. */
  resetProgress() {
    libraryStore.set({ progress: {} })
  },
  clearWatchlist() {
    libraryStore.set({ watchlist: [], watchlistOrder: [] })
  },
}

/** A length in seconds as whole minutes for History, or nothing when it isn't a real length. */
export const minutesOf = (seconds: number | undefined): number | undefined => (seconds && Number.isFinite(seconds) && seconds >= 30 ? Math.round(seconds / 60) : undefined)

export const episodeKey = (showId: number, e: EpisodeRef) => `show:${showId}:s${e.season}e${e.episode}`
/** An episode as the rewatch and shuffle lists keep it: "s3e7". */
export const episodeCode = (e: EpisodeRef) => `s${e.season}e${e.episode}`

export function advanceRewatch(rewatches: Library['rewatches'], key: string, episode: EpisodeRef): Library['rewatches'] {
  const current = rewatches?.[key]
  if (!current || current.watched.includes(episodeCode(episode))) return rewatches
  return { ...rewatches, [key]: { ...current, watched: [...current.watched, episodeCode(episode)] } }
}

/** Drops the overview so hundreds of entries stay small in storage. */
export function slim(item: MediaItem): MediaItem {
  return { ...item, overview: item.overview.length > 240 ? `${item.overview.slice(0, 237)}…` : item.overview }
}
