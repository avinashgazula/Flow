import { useQuery } from '@tanstack/react-query'
import { useLayoutEffect, useRef, useState } from 'react'
import ContextMenu, { type MenuItem } from '../../components/ContextMenu'
import { Plate } from '../../components/Frame'
import { Icon } from '../../components/Icon'
import { onRowKeyDown, RowArrows, useRowArrows } from '../../components/listNav'
import { SectionHeader } from '../../components/SectionHeader'
import { Select } from '../../components/Select'
import { q } from '../../lib/queries'
import { mediaKey, useLibrary } from '../../lib/store/library'
import { titleLibrary } from '../../lib/store/titleLibrary'
import { useSettings } from '../../lib/store/settings'
import { formatCompact, spokenDuration, userLocale, useMinuteTick } from '../../lib/time'
import type { Episode, MediaDetail } from '../../lib/tmdb/types'
import { isAired, isWatched } from '../../lib/watching'
import { cardOf, formatDay, isNew, isPlaceholderName, realSeasons, todayOf } from './logic'
import { episodesUpTo } from './upToHere'
import s from './Episodes.module.css'

const label = (n: number) => (n === 0 ? 'Specials' : `Season ${n}`)

/** A season's episodes as one row of equal cards under a "Season N" title that is also the season picker. The row opens at
 *  the episode to watch next. Each card is a 16:9 still, a muted "Episode N", the title on one line, runtime and rating, and the
 *  air date; a thin red bar shows how far in, a check that it is watched. An episode with no still of its own shows the
 *  show's backdrop, dimmed, with its number large over it, so there is never an empty box. With Episode Spoilers off, an aired
 *  episode not yet watched keeps its still blurred and its title and rating are unchanged (they give nothing away). */
export function Episodes({ detail, initial, next, onPlay }: { detail: MediaDetail; initial?: number; next?: { season: number; episode: number }; onPlay: (e: { season: number; episode: number }) => void }) {
  const specials = useSettings((x) => x.showSpecialsSeason)
  const spoilers = useSettings((x) => x.showEpisodeSpoilers)
  const seasons = realSeasons(detail.seasons, specials)
  const fallback = detail.lastEpisode?.season ?? seasons[0]?.number ?? 1
  const [season, setSeason] = useState(initial && seasons.some((x) => x.number === initial) ? initial : seasons.length > 1 ? (seasons.find((x) => x.number === 1)?.number ?? fallback) : fallback)
  // Specials turned off while they were the season in view.
  const shown = seasons.some((x) => x.number === season) ? season : (seasons[0]?.number ?? season)
  const { data: episodes, isPending } = useQuery(q.season(detail.id, shown))
  const watchedEpisodes = useLibrary((l) => l.watchedEpisodes)
  const rewatches = useLibrary((l) => l.rewatches)
  const lib = { watchedEpisodes, rewatches }
  const progress = useLibrary((l) => l.progress[mediaKey('show', detail.id)])
  const now = useMinuteTick()
  const today = todayOf(now)
  const item = cardOf(detail)
  // What Watch Season acts on: the aired episodes of this season. All of them watched makes it Unwatch Season.
  const airedList = (episodes ?? []).filter((e) => isAired(e.airDate, today)).map((e) => ({ season: e.season, episode: e.number }))
  const seasonDone = airedList.length > 0 && airedList.every((e) => isWatched(lib, detail.id, e))

  // The row opens at the next episode to watch (once, when its season's episodes arrive); another season opens at its first.
  const row = useRef<HTMLOListElement>(null)
  const arrows = useRowArrows(row)
  const opened = useRef<number | undefined>(undefined)
  useLayoutEffect(() => {
    const list = row.current
    if (!list || !episodes || opened.current === shown) return
    opened.current = shown
    const card = next && next.season === shown ? list.querySelector<HTMLElement>(`[data-episode="${next.episode}"]`) : null
    list.scrollLeft = card ? Math.max(0, card.offsetLeft - parseFloat(getComputedStyle(list).paddingLeft)) : 0
  }, [episodes, shown, next])

  const picker =
    seasons.length > 1 ? (
      <Select
        variant="heading"
        label="Season"
        value={shown}
        options={seasons.map((x) => ({ value: x.number, label: label(x.number) }))}
        onChange={setSeason}
      />
    ) : undefined

  return (
    <section className={s.section} data-row-section="" aria-label="Episodes">
      <SectionHeader
        title={label(shown)}
        picker={picker}
        end={
          <>
            {/* The arrows show only under the pointer: first, so the action keeps to the page's edge without them. */}
            <RowArrows title="Episodes" canBack={arrows.canBack} canForward={arrows.canForward} onScroll={arrows.scroll} />
            {airedList.length > 0 && (
              <button type="button" className={`text-action ${s.season}`} onClick={() => (seasonDone ? titleLibrary.markUnwatched(item, airedList) : titleLibrary.markEpisodesWatched(item, airedList))}>
                {seasonDone ? 'Unwatch Season' : 'Watch Season'}
              </button>
            )}
          </>
        }
      />
      <ol className={s.row} ref={row} onKeyDown={onRowKeyDown}>
        {isPending
          ? Array.from({ length: 6 }, (_, i) => <li key={i} className={s.ghost} aria-hidden />)
          : episodes?.map((e) => {
              const aired = !e.airDate || e.airDate <= today
              const ref = { season: e.season, episode: e.number }
              const done = isWatched(lib, detail.id, ref)
              const partial = progress?.episode?.season === e.season && progress.episode.episode === e.number && progress.duration > 0 ? progress.position / progress.duration : undefined
              const veiled = !spoilers && isAired(e.airDate, today) && !done
              return <EpisodeCard key={e.id} episode={e} backdrop={detail.backdrop ?? detail.poster} aired={aired} watched={done} partial={partial} veiled={veiled} now={now} onPlay={() => onPlay(ref)} onToggle={() => (done ? titleLibrary.markUnwatched(item, [ref]) : titleLibrary.markEpisodesWatched(item, [ref]))} onUpToHere={() => titleLibrary.markEpisodesWatched(item, episodesUpTo(episodes, e))} />
            })}
      </ol>
      {!isPending && episodes?.length === 0 && <p className={s.empty}>TMDB doesn’t list episodes for this season yet.</p>}
    </section>
  )
}

function EpisodeCard({
  episode: e,
  backdrop,
  aired,
  watched,
  partial,
  veiled,
  now,
  onPlay,
  onToggle,
  onUpToHere,
}: {
  episode: Episode
  /** The show's own artwork, for an episode that has no still. */
  backdrop?: string
  aired: boolean
  watched: boolean
  partial?: number
  veiled: boolean
  now: number
  onPlay: () => void
  onToggle: () => void
  onUpToHere: () => void
}) {
  const day = formatDay(e.airDate, userLocale)
  // An episode with no name of its own is "Episode 7" once, in the name's place.
  const untitled = isPlaceholderName(e.name, e.number)
  const spoken = [
    `Episode ${e.number}`,
    untitled ? undefined : e.name,
    aired ? (day ? `aired ${day}` : undefined) : `airs ${day ?? 'soon'}`,
    e.runtime ? spokenDuration(e.runtime * 60) : undefined,
    watched ? 'watched' : partial !== undefined ? 'in progress' : undefined,
  ]
    .filter(Boolean)
    .join(', ')
  // The apps' episode menu: play it, mark it either way, or mark it and every episode before it in the season.
  const items: MenuItem[] = [
    { id: 'play', label: 'Play', icon: 'play', onSelect: onPlay },
    { id: 'toggle', label: watched ? 'Mark as Unwatched' : 'Mark as Watched', icon: watched ? 'close' : 'check', onSelect: onToggle },
    { id: 'upTo', label: 'Mark Watched Up to Here', icon: 'check', onSelect: onUpToHere },
  ]
  const facts = [e.runtime ? formatCompact(e.runtime * 60) : undefined, e.rating ? e.rating.toFixed(1) : undefined].filter(Boolean).join(' · ')
  const date = aired ? day : day ? `Airs ${day}` : 'Not yet aired'
  const fresh = aired && !watched && isNew(e.airDate, now)
  const fraction = watched ? 1 : partial
  const own = !!e.still
  return (
    <li className={s.item} data-dimmed={aired ? undefined : ''} data-episode={e.number}>
      <button type="button" className={s.open} onClick={onPlay} disabled={!aired}>
        <span className="sr-only">{spoken}</span>
        <span className={s.thumb} data-veiled={veiled && own ? '' : undefined} data-stand={own ? undefined : ''} aria-hidden="true">
          <Plate shape="still" artPath={e.still ?? backdrop} artKind={own ? 'still' : 'backdrop'} sizes="280px" progress={fraction !== undefined && fraction > 0 ? fraction : undefined} stand={own ? undefined : String(e.number)} fallback={`Episode ${e.number}`} hideStrip />
        </span>
        <span className={s.text} aria-hidden="true">
          <span className={s.num}>
            {untitled ? (fresh ? '' : '\u00a0') : `Episode ${e.number}`}
            {fresh && <b className={s.fresh}>{untitled ? 'New' : ' · New'}</b>}
          </span>
          <span className={s.name}>{untitled ? `Episode ${e.number}` : e.name}</span>
          <span className={s.fact}>{facts || ' '}</span>
          <span className={s.fact}>{date || ' '}</span>
        </span>
      </button>
      {aired && <ContextMenu label={`More options for episode ${e.number}, ${e.name}`} items={items} className={s.more} />}
      {aired && (
        <button type="button" className={s.mark} data-on={watched ? '' : undefined} onClick={onToggle} aria-label={`${watched ? 'Mark as unwatched' : 'Mark as watched'}: episode ${e.number}, ${e.name}`}>
          {/* An empty circle until it is watched, then the check: the state is the shape, not only the colour. */}
          {watched ? <Icon name="check" size={16} strokeWidth={2.8} /> : <span className={s.box} aria-hidden="true" />}
        </button>
      )}
    </li>
  )
}
