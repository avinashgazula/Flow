import { useQuery } from '@tanstack/react-query'
import { posterOf } from '../lib/ratings/posters'
import { useEffect, useState, type ReactNode } from 'react'
import { prefetchDetail, q } from '../lib/queries'
import { lastSourceStore } from '../lib/sources/lastSource'
import { useStore } from '../lib/store/createStore'
import { useLibrary, type Progress } from '../lib/store/library'
import { useSettings, useSkipDetails } from '../lib/store/settings'
import { userLocale, useHourTick, useMinuteTick } from '../lib/time'
import type { MediaItem } from '../lib/tmdb/types'
import { useNearScreen } from '../lib/useNearScreen'
import { posterMarks, isTrackedShow, useOnServer, watchedMovieKeys, watchedShowsOf } from '../features/home/marks'
import { pickCaption, spokenPick, spokenResume, startedPrint, watchedFraction, type PickDetail } from '../features/home/logic'
import { posterCaption } from '../features/home/posterText'
import { LazyCardMenu } from '../features/home/LazyCardMenu'
import { continueLink } from '../features/home/skipDetails'
import { FrameCard } from './Frame'

/* The two kinds of item every browsing screen lists: a title not started (a poster with a printed line only) and
   a title started (a still with a red bar for how far you are). Home, Explore, Search and Library use
   these, so one title looks the same wherever it turns up. */

export const posterSizes = '(max-width: 720px) 112px, 200px'

/** The title's detail (runtime, seasons), fetched once the item has stayed near the screen for a moment:
 *  a grid scrolled past quickly asks for nothing it didn't stop at. A detail that is only what the list
 *  already knew (no runtime, no seasons) doesn't count, so print never claims more than it knows. */
export function useSeenDetail(item: Pick<MediaItem, 'type' | 'id'>, needsArt = false) {
  const [near, ref] = useNearScreen<HTMLLIElement>()
  const [settled, setSettled] = useState(false)
  const tracked = useLibrary((l) => item.type === 'show' && isTrackedShow(l, item.id))
  // A title read from a tracker's history comes without artwork, so its detail is wanted for that alone.
  const wanted = tracked || needsArt
  useEffect(() => {
    if (!wanted || !near) return
    const timer = setTimeout(() => setSettled(true), 250)
    return () => clearTimeout(timer)
  }, [wanted, near])
  const { data } = useQuery({ ...q.detail(item.type, item.id), enabled: wanted && settled })
  const detail: PickDetail | undefined = data && (data.runtime || data.seasons.length) ? data : undefined
  return [ref, detail, data] as const
}

/** A title: its poster, its name, and a line under the name only when there is something to say: New episode, Watched, On server, and the year when Show Release Year
 *  is on. A series part way
 *  through has a bar for how far, the only thing drawn over the artwork. The same on every page, as the apps do.
 *  Every poster has the card menu (Play, Watchlist, Share and the rest) on its More button (a mouse or a keyboard), right-click and long press. */
export function PosterItem({ item, meta, sizes = posterSizes, menu = true, children }: { item: MediaItem; meta?: string; sizes?: string; menu?: boolean; children?: ReactNode }) {
  const now = useHourTick()
  const [itemRef, detail, full] = useSeenDetail(item, !item.poster)
  const history = useLibrary((l) => l.history)
  const episodes = useLibrary((l) => l.watchedEpisodes)
  const rewatches = useLibrary((l) => l.rewatches)
  const showWatched = useSettings((x) => x.showWatchedBadges)
  const showEpisodes = useSettings((x) => x.showEpisodesRemaining)
  const onServer = useOnServer(item)
  // Show Titles Under Posters and Show Release Year (the apps' Posters switches); absent is the apps' default.
  const showTitles = useSettings((x) => x.showPosterTitles !== false)
  const showYear = useSettings((x) => x.showReleaseYear === true)
  const caption = posterCaption(item, { showTitles, showYear }, meta)
  const shows = watchedShowsOf(episodes, rewatches)
  const marks = posterMarks(item, { movies: watchedMovieKeys(history), shows }, detail, now, { watched: showWatched, episodes: showEpisodes }, onServer)
  const episode = pickCaption(item, detail, now, shows.get(item.id))
  return (
    <FrameCard
      link={{ to: '/title/$type/$id', params: { type: item.type, id: item.id } }}
      itemRef={itemRef}
      shape="poster"
      artPath={posterOf(item.poster ? item : { ...item, poster: full?.poster })}
      sizes={sizes}
      progress={marks.progress}
      print={[...episode, ...marks.parts, ...(marks.tail ?? [])]}
      title={caption.title}
      meta={caption.meta}
      label={[spokenPick(item, detail), marks.spoken, episode.length ? 'new episode' : undefined].filter(Boolean).join(', ')}
      fallback={item.title}
      onIntent={() => prefetchDetail(item)}
    >
      {menu && <LazyCardMenu item={item} />}
      {children}
    </FrameCard>
  )
}

/** Something started, as a still: a red bar for how far, then its name, and the episode and the time left (in red)
 *  under it. */
export function ResumeItem({ p, sizes, children }: { p: Progress; sizes: string; children?: ReactNode }) {
  const now = useMinuteTick()
  const last = useStore(lastSourceStore, (st) => st.byTitle[p.key])
  const still = p.episode?.still
  const skipDetails = useSkipDetails()
  return (
    <FrameCard
      link={continueLink({ item: p.item, progress: p }, skipDetails)}
      shape="still"
      artPath={still ?? p.item.backdrop}
      artKind={still ? 'still' : 'backdrop'}
      sizes={sizes}
      progress={watchedFraction(p)}
      print={startedPrint(p)}
      title={p.item.title}
      label={spokenResume(p, now, userLocale, last)}
      fallback={p.item.title}
      onIntent={() => prefetchDetail(p.item)}
    >
      {children}
    </FrameCard>
  )
}
