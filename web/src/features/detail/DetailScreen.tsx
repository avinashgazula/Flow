import { useQuery } from '@tanstack/react-query'
import { Link, useNavigate, useRouter } from '@tanstack/react-router'
import { lazy, Suspense, useEffect, useId, useMemo, useRef, useState } from 'react'
import { Artwork } from '../../components/Artwork'
import type { PrintPart } from '../../components/Frame'
import { Icon, type IconName } from '../../components/Icon'
import { MenuPanel, type MenuItem } from '../../components/ContextMenu'
import { PosterRow } from '../../components/PosterRow'
import { SectionHeader } from '../../components/SectionHeader'
import { genreNames } from '../../lib/genres'
import { q } from '../../lib/queries'
import { buildICS, downloadICS, icsFileName } from '../../lib/ics'
import type { PlaybackRequest, Source } from '../../lib/sources'
import { library, libraryStore, mediaKey, useLibrary } from '../../lib/store/library'
import { titleLibrary } from '../../lib/store/titleLibrary'
import { useSettings } from '../../lib/store/settings'
import { userLocale, useMinuteTick } from '../../lib/time'
import type { MediaDetail, MediaType } from '../../lib/tmdb/types'
import { useNearScreen } from '../../lib/useNearScreen'
import { allWatched, nextUp, pickShuffle, watchedEpisodes } from '../../lib/watching'
import { watchedFraction } from '../home/logic'
import { eventFileName, icsEvent } from '../library/calendar'
import { RetryAction, StateView, errorMessage } from '../explore/Controls'
import { About } from './About'
import { CollectionRow } from './CollectionRow'
import { Ratings } from './Ratings'
import { RequestButton } from './RequestButton'
import { Episodes } from './Episodes'
import { airedRefs, airsLine, cardOf, nextEpisodeEntry, relatedRows, playLabel, progressPrint, todayOf } from './logic'
import { fetchEpisodes, useShowEpisodes } from './shows'
import { StarRating, useRating } from './StarRating'
import { HeroGhost, TitleHero } from './TitleHero'
import { useSourceSearch } from './useSourceSearch'
import { carrySelection } from '../../lib/sources/selection'
import { hasProviders, WhereToWatch } from './WhereToWatch'
import s from './DetailScreen.module.css'

const TrailerSheet = lazy(() => import('./TrailerSheet'))
const Reviews = lazy(() => import('./Reviews'))
const loadSourcePicker = () => import('../sources/SourcePicker')
const SourcePicker = lazy(() => loadSourcePicker().then((m) => ({ default: m.SourcePicker })))

/** A title's page. At the top the artwork runs full bleed under the top bar and fades into the page, with the title's logo and one line
 *  of facts over it (TitleHero, as Home's lead). Then one row of ratings, the synopsis, and the one solid Play with a row of equal
 *  round buttons for what the viewer can do with the title (More holds the rest, and the sources). Below, told apart by space and
 *  their titles: cast, episodes, where to watch, reviews, more like it. */
export function DetailScreen({ type, id, initialSeason, autoPlay }: { type: MediaType; id: number; initialSeason?: number; autoPlay?: boolean }) {
  const { data: d, isPlaceholderData, isError, error, refetch, isRefetching } = useQuery(q.detail(type, id))
  const navigate = useNavigate()
  const router = useRouter()
  const now = useMinuteTick()
  const [trailer, setTrailer] = useState(false)
  const [picker, setPicker] = useState(false)
  const [note, setNote] = useState('')
  const key = mediaKey(type, id)
  const progress = useLibrary((l) => l.progress[key])
  const inWatchlist = useLibrary((l) => l.watchlist.some((e) => e.key === key))
  const isFavourite = useLibrary((l) => l.favourites.some((e) => e.key === key))
  const watched = useLibrary((l) => l.history.some((e) => e.key === key && !e.episode))
  const watchedMap = useLibrary((l) => l.watchedEpisodes)
  const rewatch = useLibrary((l) => l.rewatches?.[key])
  const score = useRating({ type, id })
  const textSize = useSettings((x) => x.detailTextSize)
  const showWhere = useSettings((x) => x.showWhereToWatch)
  const showWatchedMark = useSettings((x) => x.showWatchedBadges)
  const showReviews = useSettings((x) => x.showReviews)
  const [nearReviews, reviewsRef] = useNearScreen<HTMLDivElement>()
  const today = todayOf(now)

  useEffect(() => {
    window.scrollTo(0, 0)
  }, [])

  // A series' aired episodes, from every season, for what is next, Shuffle and marking the show watched.
  const loaded = !!d && !isPlaceholderData
  const episodes = useShowEpisodes(d, type === 'show' && loaded, today)
  const seen = useMemo(() => watchedEpisodes({ watchedEpisodes: watchedMap, rewatches: rewatch ? { [key]: rewatch } : {} }, id), [watchedMap, rewatch, key, id])
  const showDone = type === 'show' && episodes.ready && allWatched(episodes.aired, seen)

  // What Play starts: the episode being watched, else the next one not watched (a rewatch counts its own), else
  // the first one of a series.
  const firstEpisode = type === 'show' ? { season: d?.seasons.find((x) => x.number > 0)?.number ?? 1, episode: 1 } : undefined
  const upNext = type === 'show' ? (nextUp(episodes.aired, seen) ?? firstEpisode) : undefined
  const target = progress?.episode ?? upNext

  // Play is a button, not a link, so the router never sees the intent a link gets: warm the player's page and its
  // video engine when a pointer or finger reaches Play, so the click doesn't wait on code.
  const warmed = useRef(false)
  const warmPlayer = () => {
    if (warmed.current) return
    warmed.current = true
    void router.preloadRoute({ to: '/watch/$type/$id', params: { type, id } })
    void import('../player/engine').then((m) => m.warmEngines())
  }

  const play = (episode?: { season: number; episode: number }, source?: Source, replace?: boolean) => {
    const at = episode ?? target
    void navigate({ to: '/watch/$type/$id', params: { type, id }, search: { ...(at ? { season: at.season, episode: at.episode } : {}), ...(source ? { source: source.id } : {}) }, replace })
  }

  useEffect(() => {
    // ?play= is a Play button that arrives through this page: it takes this page's place in the history, or Close in the
    // player would come back here and start playing again.
    if (autoPlay && d && !isPlaceholderData) play(undefined, undefined, true)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [autoPlay, isPlaceholderData])

  // The sources, asked for as soon as the details (and so the IMDb id) are in: Play opens the picker when Settings says to
  // choose, and the picker opens on the same answer, already filled in.
  const request: PlaybackRequest | undefined = useMemo(
    () => (d ? { item: cardOf(d), type, tmdbId: d.id, imdbId: d.imdb, season: target?.season, episode: target?.episode } : undefined),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [d?.id, d?.imdb, d?.title, type, target?.season, target?.episode],
  )
  // A series that has watched episodes and no resume point waits for its episodes: the one to search for is the next.
  const knowsTarget = type !== 'show' || !!progress?.episode || seen.length === 0 || episodes.ready
  const search = useSourceSearch(request, loaded && knowsTarget)
  const pickerHasSources = search.choose && search.sources.length > 0
  useEffect(() => {
    if (pickerHasSources) void loadSourcePicker().catch(() => {})
  }, [pickerHasSources])
  if (isError && !d) {
    return (
      <div className="page">
        <StateView heading="h1" icon="info" title="Couldn’t Load This Title" message={errorMessage(error)} action={<RetryAction error={error} onRetry={() => void refetch()} busy={isRefetching} />} />
      </div>
    )
  }
  if (!d) return <Ghost />

  const label = playLabel(d, progress, upNext, now, userLocale)
  const card = cardOf(d)
  const trailers = d.trailers ?? []
  const isWatched = type === 'movie' ? watched : showDone
  const ready = loaded && (type === 'movie' || episodes.ready)
  // A title watched through says so on its strip, with every hole filled, as its poster does on Home.
  const marked = isWatched && showWatchedMark && !progress
  const fraction = progress ? watchedFraction(progress) : marked ? 1 : undefined
  const related = relatedRows(d)
  const airs = airsLine(d.nextEpisode, now, userLocale)

  /** Shuffle: a random episode, one not yet picked this round, preferring one not yet watched. */
  async function shuffle() {
    const all = await fetchEpisodes(d!)
    const lib = libraryStore.get()
    const pick = pickShuffle(airedRefs(all, today), lib.shuffled?.[key] ?? [], watchedEpisodes(lib, id))
    if (!pick) {
      setNote('Nothing to shuffle yet.')
      return
    }
    titleLibrary.rememberShuffled(card, pick.played)
    play(pick.pick)
  }
  // One .ics event, the same one Upcoming makes for this episode, so adding it twice updates it.
  function addToCalendar() {
    const entry = nextEpisodeEntry(d!)
    if (!entry) return
    const file = icsFileName(eventFileName(entry))
    downloadICS(buildICS([icsEvent(entry)], Date.now()), file)
    setNote(`Saved ${file}. Open it to add the episode to your calendar.`)
  }
  const toggleWatched = () => {
    if (type === 'movie') return watched ? titleLibrary.markUnwatched(card) : library.markWatched(card, undefined, d.runtime)
    return showDone ? titleLibrary.markUnwatched(card, episodes.aired) : titleLibrary.markEpisodesWatched(card, episodes.aired)
  }

  const menu: MenuItem[] = [
    ...(trailers.length > 0 ? [{ id: 'trailer', label: 'Trailer', icon: 'trailer' as const, onSelect: () => setTrailer(true) }] : []),
    { id: 'sources', label: 'Choose Source', icon: 'stack', onSelect: () => setPicker(true) },
    ...(type === 'show' ? [{ id: 'shuffle', label: 'Shuffle', icon: 'refresh' as const, onSelect: () => (ready ? void shuffle() : undefined) }] : []),
    ...(type === 'show' ? [{ id: 'rewatch', label: rewatch ? 'End Rewatch' : 'Rewatch', icon: 'history' as const, onSelect: () => (rewatch ? titleLibrary.endRewatch(card) : titleLibrary.startRewatch(card)) }] : []),
    ...(airs ? [{ id: 'calendar', label: 'Add to Calendar', icon: 'calendar' as const, onSelect: addToCalendar }] : []),
    {
      id: 'share',
      label: 'Share',
      icon: 'share',
      onSelect: () =>
        void share(d).then((didCopy) => {
          if (didCopy) setNote('Link copied.')
        }),
    },
  ]

  return (
    <article className="page">
     <TitleHero detail={d} genres={genreNames(d.genres, type)}>
      {fraction !== undefined && (
        <>
          <div className={s.progress} role="img" aria-label={`${Math.round(fraction * 100)} percent watched`}>
            <i style={{ width: `${fraction * 100}%` }} />
          </div>
          <p className={s.print}>{printText(progressPrint(d, progress, now, userLocale))}</p>
        </>
      )}
     </TitleHero>
     <div className={s.wrap} data-text={textSize === 'standard' ? undefined : textSize}>
      <div className={s.info}>
       <div className={s.main}>
        <div className={s.actions}>
          <button className={`btn btn-primary btn-large ${s.play}`} onClick={() => {
            warmPlayer()
            if (search.choose) setPicker(true)
            else play()
          }} onPointerEnter={warmPlayer} onFocus={warmPlayer} aria-label={label.spoken}>
            <Icon name="play" size={18} /> <span className={s.playText}><PlayText text={label.text} /></span>
          </button>
          <div className={s.round} role="group" aria-label="Your list">
            <RoundAction label="Watchlist" icon="plus" on={inWatchlist} onClick={() => library.toggleWatchlist(card)} />
            <RoundAction label="Watched" icon="check" on={isWatched} onClick={toggleWatched} disabled={!ready} />
            <RoundAction label="Favourite" icon="heart" on={isFavourite} onClick={() => library.toggleFavourite(card)} />
            <MoreAction items={menu} />
          </div>
        </div>

        <Synopsis tagline={d.tagline} overview={d.overview} loaded={loaded} />

        <div className={s.requestRow}>
          <RequestButton detail={d} onServer={!search.finished || search.sources.some((x) => x.origin === 'jellyfin' || x.origin === 'emby' || x.origin === 'plex')} onNote={setNote} />
        </div>

        {airs && (
          <p className={s.airs}>
            <Icon name="calendar" size={15} />
            <span aria-label={airs.spoken}>{airs.text}</span>
          </p>
        )}

        {(isWatched || score !== undefined) && (
          <div className={s.rating}>
            <span className={s.ratingLabel}>Your Rating</span>
            <StarRating item={card} />
          </div>
        )}
        {rewatch && <p className={s.status}>Rewatching: Next Up restarts from S1 E1.</p>}
        <p className={s.status} role="status">
          {note}
        </p>
       </div>

       <div className={s.side}>
        <Ratings detail={d} ready={loaded} />

        {d.crew.length > 0 && (
          <dl className={s.crew}>
            {d.crew.slice(0, 4).map((c) => (
              <div key={`${c.id}${c.role}`}>
                <dt>{c.role}</dt>
                <dd>
                  <Link to="/person/$id" params={{ id: c.id }} className="quiet-link">
                    {c.name}
                  </Link>
                </dd>
              </div>
            ))}
          </dl>
        )}
       </div>
      </div>

      {d.cast.length > 0 && <Cast cast={d.cast} />}

      {type === 'show' && d.seasons.length > 0 && !isPlaceholderData && <Episodes detail={d} initial={initialSeason ?? target?.season} next={target} onPlay={(e) => play(e)} />}

      {showWhere && hasProviders(d.providers) && <WhereToWatch providers={d.providers} />}

      {showReviews && loaded && (
        <div ref={reviewsRef}>
          {nearReviews && (
            <Suspense fallback={null}>
              <Reviews type={type} id={id} imdb={d.imdb} />
            </Suspense>
          )}
        </div>
      )}

      {type === 'movie' && <CollectionRow detail={d} now={now} />}
      <PosterRow title="More Like This" items={d.recommendations} now={now} />
      {related.similar && <PosterRow title="Similar" items={d.similar} now={now} />}

      {!isPlaceholderData && <About detail={d} />}

      {trailer && trailers.length > 0 && (
        <Suspense fallback={null}>
          <TrailerSheet videos={trailers} title={d.title} onClose={() => setTrailer(false)} />
        </Suspense>
      )}
      {picker && request && (
        <Suspense fallback={null}>
          <SourcePicker
            request={request}
            seed={loaded && knowsTarget && !search.idle ? search : undefined}
            onPick={(source, candidates) => {
              carrySelection(request, source, candidates)
              setPicker(false)
              play(undefined, source)
            }}
            onClose={() => setPicker(false)}
          />
        </Suspense>
      )}
     </div>
    </article>
  )
}

/** "Play S1 E1 · ends 21:30" with the episode code in muted type, so the verb stays the first thing read. */
function PlayText({ text }: { text: string }) {
  const m = /^(\S+)( S\d+ E\d+)(.*)$/.exec(text)
  if (!m) return text
  return (
    <>
      {m[1]}
      <span className={s.playCode}>{m[2]}</span>
      {m[3]}
    </>
  )
}

/** The tagline and overview: the overview clamped to a few lines, with More when it is longer. Its room is kept while the details
 *  load, so Play below it does not move when the words arrive. */
const clampAt = 220
function Synopsis({ tagline, overview, loaded }: { tagline?: string; overview: string; loaded: boolean }) {
  const [open, setOpen] = useState(false)
  const id = useId()
  if (!loaded && !overview) return <div className={s.synopsisGhost} aria-hidden="true" />
  if (!overview && !tagline) return null
  const long = overview.length > clampAt
  return (
    <div className={s.synopsis}>
      {tagline && <p className={s.tagline}>{tagline}</p>}
      {overview && (
        <p id={id} className={`reading ${s.overview}`} data-clamped={long && !open ? '' : undefined}>
          {overview}
        </p>
      )}
      {long && (
        <button type="button" className={`text-action ${s.moreText}`} onClick={() => setOpen(!open)} aria-expanded={open} aria-controls={id}>
          {open ? 'Less' : 'More'}
        </button>
      )}
    </div>
  )
}

/** One of the round buttons under Play: the same size, an icon, a spoken name, inverted while it is on (and a toggle for a screen
 *  reader, so "on" is not told by colour alone). */
function RoundAction({ label, icon, on, onClick, disabled }: { label: string; icon: IconName; on?: boolean; onClick: () => void; disabled?: boolean }) {
  return (
    <button type="button" className={s.roundButton} onClick={disabled ? undefined : onClick} aria-label={label} aria-pressed={on} title={label} data-on={on ? '' : undefined} aria-disabled={disabled || undefined}>
      <Icon name={on && icon === 'plus' ? 'check' : icon} size={22} strokeWidth={2.4} />
    </button>
  )
}

/** The last round button: the rest of what can be done with the title, in a menu. */
function MoreAction({ items }: { items: MenuItem[] }) {
  const trigger = useRef<HTMLButtonElement>(null)
  const [at, setAt] = useState<DOMRect | null>(null)
  return (
    <>
      <button ref={trigger} type="button" className={s.roundButton} aria-label="More" title="More" aria-haspopup="menu" aria-expanded={at !== null} onClick={() => setAt(at ? null : trigger.current!.getBoundingClientRect())}>
        <Icon name="more" size={22} strokeWidth={2.8} />
      </button>
      {at && <MenuPanel label="More" items={items} anchor={at} keep={trigger} onClose={(back) => (setAt(null), back && trigger.current?.focus())} />}
    </>
  )
}

/** The cast as one row of round photos, each with the name and the role under it; initials in a tinted circle when TMDB has no
 *  photo. Every cell is the same size, so a long name is cut with an ellipsis instead of making its cell taller. */
const castShown = 20
function Cast({ cast }: { cast: MediaDetail['cast'] }) {
  const row = useRef<HTMLUListElement>(null)
  const scroll = (direction: 1 | -1) => row.current?.scrollBy({ left: direction * row.current.clientWidth * 0.85, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' })
  return (
    <section className={s.section} aria-labelledby="cast-title">
      <SectionHeader
        id="cast-title"
        title="Cast"
        end={
          <div className={s.arrows}>
            <button type="button" className="btn btn-secondary btn-circle btn-compact" onClick={() => scroll(-1)} aria-label="Scroll Cast back">
              <Icon name="chevronLeft" size={16} strokeWidth={2.6} />
            </button>
            <button type="button" className="btn btn-secondary btn-circle btn-compact" onClick={() => scroll(1)} aria-label="Scroll Cast forward">
              <Icon name="chevronRight" size={16} strokeWidth={2.6} />
            </button>
          </div>
        }
      />
      <ul className={s.castRow} ref={row}>
        {cast.slice(0, castShown).map((c) => (
          <li key={`${c.id}${c.role}`}>
            <Link to="/person/$id" params={{ id: c.id }} className={s.person}>
              <Artwork path={c.profile} kind="profile" alt="" sizes="104px" className={s.face} fallback={initials(c.name)} />
              <span className={s.personName}>{c.name}</span>
              <span className={s.personRole}>{c.role || '\u00a0'}</span>
            </Link>
          </li>
        ))}
      </ul>
    </section>
  )
}

const initials = (name: string) =>
  name
    .split(' ')
    .filter(Boolean)
    .map((w) => w[0])
    .slice(0, 2)
    .join('')
    .toUpperCase()

/** The page's shape before anything is known, so nothing moves when it arrives. */
function Ghost() {
  return (
    <div className="page" aria-busy>
      <HeroGhost />
    </div>
  )
}

/** What a still's print said on the old strip, as one plain mono line: "2024 · 2H 47 · ENDS 22:56". */
function printText(parts: PrintPart[]): string {
  return parts
    .map((p) => (typeof p === 'string' ? p : 'key' in p ? p.key : p.text))
    .filter(Boolean)
    .join(' · ')
}

/** Opens the system's share sheet, or copies the link; true when it copied, so the button can say so. */
async function share(d: MediaDetail): Promise<boolean> {
  const url = location.href.split('?')[0]!
  if (navigator.share) {
    await navigator.share({ title: d.title, text: d.overview.slice(0, 140), url }).catch(() => {})
    return false
  }
  return navigator.clipboard?.writeText(url).then(() => true, () => false) ?? false
}
