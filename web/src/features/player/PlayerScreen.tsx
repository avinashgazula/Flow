import { useQuery } from '@tanstack/react-query'
import { useNavigate, useRouter } from '@tanstack/react-router'
import { useEffect, useLayoutEffect, useRef, useState, type RefObject } from 'react'
import { q } from '../../lib/queries'
import { queryClient } from '../../lib/queryClient'
import { browserCapabilities, findSources, rememberSource, type PlaybackRequest, type Source } from '../../lib/sources'
import { canBeSlate, looksLikeSlate, slateStopped, slateTriedNext } from '../../lib/sources/slate'
import { lastSourceStore, matchLastSource } from '../../lib/sources/lastSource'
import { normaliseSourceOrdering } from '../../lib/sources/sourceSettings'
import { recentSelection } from '../../lib/sources/selection'
import { hasPlayableAudio } from '../../lib/sources/rank'
import { library, libraryStore, mediaKey, type EpisodeRef } from '../../lib/store/library'
import { settingsStore, useSettings } from '../../lib/store/settings'
import { filmCreditsScenes } from '../../lib/tmdb/creditsScenes'
import { imageURL } from '../../lib/tmdb/images'
import type { Episode, MediaDetail, MediaItem, MediaType } from '../../lib/tmdb/types'
import { SourcePicker } from '../sources/SourcePicker'
import { ConnectingView, ErrorView } from './ConnectingView'
import { Controls } from './Controls'
import { PlayerController, usePlayer } from './controller'
import { canUseMediaEngine } from '../../lib/media/support'
import { isReadable } from '../../lib/sources/proxy'
import { pictureMissing } from './silence'
import { attachSource, warmEngines, type Engine } from './engine'
import { mediaErrorMessage, PlaybackError } from './errors'
import { episodeLine } from './format'
import { NoSoundNotice } from './NoSound'
import { PlaybackInfo } from './PlaybackInfo'
import { FilmExtras } from './FilmExtrasPanel'
import { PictureSubtitles } from './PictureSubtitles'
import { currentConnection, overLimit, playbackPreferences, resolutionLimit } from './preferences'
import { Buffering, FeedbackFlash, Notes, SubtitleOverlay, TapLayer } from './Overlays'
import { demoSegments, segmentsFromChapters, type SkipSegment } from './segments'
import { lookupSegments } from './segmentSources'
import { cutShort } from './switchPosition'
import { compatibleCut, lastSources, matchSource, nextEpisode, nextSource, recoveryPoint, resolutionHeight, resumePosition, reusableSource, type NextSourceOptions, type RecoveryPoint } from './session'
import { Skip } from './Skip'
import { StillWatchingPrompt } from './StillWatchingPrompt'
import type { StillWatching } from './stillWatching'
import { detectPlatform, matroskaHandOff } from './externalPlayers'
import { StruggleNotice } from './StruggleNotice'
import { PlaybackLog } from './playbackLog'
import { UpNext } from './UpNext'
import { useServerReport } from './useServerReport'
import { useTraktScrobble } from './useTraktScrobble'
import { closeAction, previousPath } from '../../lib/playerTrail'
import { usePageTitle } from '../../lib/pageTitle'
import s from './Player.module.css'

/** How long X is held before playing at 2× speed. */
const holdKeyMs = 200
/** How long a source may show no sign of life before the next one is tried. */
const silentAfter = 20_000

type Phase = 'finding' | 'picking' | 'connecting' | 'playing' | 'error'

/** Only what a library entry needs: a full detail would store its cast and recommendations. */
const cardOf = (d: MediaItem): MediaItem => ({
  type: d.type,
  id: d.id,
  title: d.title,
  year: d.year,
  date: d.date,
  overview: d.overview,
  poster: d.poster,
  backdrop: d.backdrop,
  rating: d.rating,
  genres: d.genres,
  originalLanguage: d.originalLanguage,
})

const requestFor = (d: MediaDetail, type: MediaType, episode?: EpisodeRef): PlaybackRequest => ({
  item: cardOf(d),
  type,
  tmdbId: d.id,
  imdbId: d.imdb,
  season: episode?.season,
  episode: episode?.episode,
})

export interface PlayerScreenProps {
  type: MediaType
  id: number
  season?: number
  episode?: number
  sourceId?: string
  /** The element that goes full screen: it outlives this screen, so moving to the next episode
   *  stays full screen. */
  root: RefObject<HTMLDivElement | null>
  /** Counts episodes played one after another with nobody there. It outlives each episode's screen, so Player holds it. */
  binge: StillWatching
}

/** One title or episode, from finding a source to the last frame: the source picker or the
 *  remembered source, the connecting screen, the engine, the controls, progress and Up Next. */
export function PlayerScreen({ type, id, season, episode, sourceId, root, binge }: PlayerScreenProps) {
  const navigate = useNavigate()
  const router = useRouter()
  const key = mediaKey(type, id)
  const isShow = type === 'show'
  const epRef: EpisodeRef | undefined = isShow && season !== undefined && episode !== undefined ? { season, episode } : undefined

  const { data: detail, isPlaceholderData } = useQuery(q.detail(type, id))
  const { data: seasonEpisodes } = useQuery({ ...q.season(id, season ?? 1), enabled: !!epRef })
  const hasNextInSeason = !!seasonEpisodes?.some((e) => e.number === (episode ?? 0) + 1)
  const nextSeasonNumber = epRef && detail?.seasons.some((x) => x.number === epRef.season + 1) ? epRef.season + 1 : undefined
  const { data: nextSeasonEpisodes } = useQuery({ ...q.season(id, nextSeasonNumber ?? 1), enabled: !!seasonEpisodes && !hasNextInSeason && nextSeasonNumber !== undefined })
  const current: Episode | undefined = seasonEpisodes?.find((e) => e.number === episode)
  const next = epRef ? nextEpisode(epRef, seasonEpisodes, nextSeasonEpisodes) : undefined
  const autoplayNext = useSettings((st) => st.autoplayNext)
  const showProgress = useSettings((st) => st.showLoadingProgress !== false)

  useEffect(warmEngines, [])

  // Read once: progress changes every ten seconds while playing, and nothing here should follow it.
  const [saved] = useState(() => libraryStore.get().progress[key])
  const item: MediaItem | undefined = detail ? cardOf(detail) : saved?.item
  const title = item?.title ?? ''
  const line = epRef ? episodeLine(epRef.season, epRef.episode, current?.name) : undefined

  const [controller] = useState(() => new PlayerController())
  // A show is one title for remembered audio and subtitle picks, and its original language is what
  // "Original Language" in Settings means. A layout effect, so it's set before any engine starts.
  const originalLanguage = item?.originalLanguage
  useLayoutEffect(() => {
    controller.setContext(key, originalLanguage)
  }, [controller, key, originalLanguage])
  // The subtitle services are asked about this title or episode by its ids, and Anime Audio needs its genres.
  const imdbId = detail?.imdb
  const genres = item?.genres
  const epSeason = epRef?.season
  const epNumber = epRef?.episode
  useLayoutEffect(() => {
    controller.setTitle({ type: isShow ? 'show' : 'movie', tmdbId: id, imdbId, season: epSeason, episode: epNumber, genres: genres ?? [], original: originalLanguage })
  }, [controller, isShow, id, imdbId, epSeason, epNumber, genres, originalLanguage])
  const fit = usePlayer(controller, (st) => st.fit)
  const infoOpen = usePlayer(controller, (st) => st.info)
  const video = useRef<HTMLVideoElement>(null)
  const [phase, setPhase] = useState<Phase>('finding')
  const [source, setSource] = useState<Source | null>(null)
  const [attempt, setAttempt] = useState(0)
  const [sources, setSources] = useState<Source[]>([])
  const [error, setError] = useState<PlaybackError | null>(null)
  const [progress, setProgress] = useState(0)
  // A film's scene during or after its credits (TMDB keywords): the note at the credits, and credits that hide one
  // are never skipped by themselves. Asked for once the film is playing, and kept for good.
  const alertScenes = useSettings((st) => st.postCreditsAlert !== false) && type === 'movie'
  const { data: scenesFound } = useQuery({ queryKey: ['creditsScenes', id], queryFn: () => filmCreditsScenes(id), enabled: alertScenes && phase === 'playing', staleTime: Infinity, retry: false })
  const creditsScenes = scenesFound ?? undefined

  const [resumeAt, setResumeAt] = useState<number | null>(null)
  const [picker, setPicker] = useState(false)
  const [connectingShown, setConnectingShown] = useState(true)
  // The file is playing through the browser's own player because its host blocks web pages.
  const [blocked, setBlocked] = useState(false)
  // The Matroska engine is playing: if the sound still isn't decoded, say so (NoSoundNotice) instead of playing silently.
  const [remuxing, setRemuxing] = useState(false)
  /** The file's audio was being converted for this browser and that failed: the picture plays without sound. */
  const [convertFailed, setConvertFailed] = useState(false)
  /** The No Sound notice is on screen, so the struggling notice waits. */
  const [noSoundUp, setNoSoundUp] = useState(false)
  /** What a server, IntroDB or PublicMetaDB (or the sample data) say can be skipped, and what the file's chapter
   *  names say; the first wins, as in the apps. */
  const [looked, setLooked] = useState<SkipSegment[]>([])
  const [chapterSegments, setChapterSegments] = useState<SkipSegment[]>([])
  /** "Are You Still Watching?" is up, so the next episode waits for an answer. */
  const [asking, setAsking] = useState(false)
  const askingRef = useRef(false)
  /** The next episode has been asked for: Up Next's countdown and the stream ending can both say so. */
  const advanced = useRef(false)

  const tried = useRef(new Set<string>())
  const triedURLs = useRef(new Set<string>())
  const failed = useRef(false)
  const recovery = useRef<RecoveryPoint | undefined>(undefined)
  // Undefined is the ordinary startup error; null means no safe automatic selection remains.
  const [resumeElsewhere, setResumeElsewhere] = useState<number | null | undefined>(undefined)
  const startAt = useRef<number | undefined>(undefined)
  const forcedUniversal = useRef(new Set<string>())
  const started = useRef(false)
  const log = useRef<PlaybackLog | null>(null)
  const pressedAt = useRef(performance.now())
  /** Times a source that said nothing has given way by itself. */
  const silentSwitches = useRef(0)
  /** Where the position was when the browser's own player began to play, so the seconds played can be counted. */
  const playedFrom = useRef<number | undefined>(undefined)
  const offeredResume = useRef(false)
  const position = useRef(0)
  const length = useRef(Number.NaN)
  // The latest values, for handlers that effects registered once.
  const runtime = current?.runtime ?? detail?.runtime
  const latest = useRef({ item, epRef, current, source, sources, phase, resumeAt, next, title, picker, runtime })
  useLayoutEffect(() => {
    latest.current = { item, epRef, current, source, sources, phase, resumeAt, next, title, picker, runtime }
  })

  /** Goes on to the next episode. `automatic` is for the countdown running out, the credits being skipped by
   *  themselves or the stream ending: after enough of those in a row it asks before going on. */
  const advance = (automatic: boolean) => {
    const target = latest.current.next
    if (!target || askingRef.current || advanced.current) return
    // The sleep timer's "End of Episode or Movie": this one finishes and the player closes (see onSleepEnd).
    if (automatic && controller.sleepHold) return
    if (automatic) {
      if (binge.shouldAsk(settingsStore.get().stillWatchingAfterEpisodes)) {
        askingRef.current = true
        setAsking(true)
        controller.pause()
        return
      }
      binge.noteAutomaticAdvance()
    }
    advanced.current = true
    playEpisode(target)
  }

  const keepWatching = () => {
    const target = latest.current.next
    binge.noteInteraction()
    askingRef.current = false
    setAsking(false)
    if (!target) return
    advanced.current = true
    playEpisode(target)
  }

  const save = () => {
    const { item: it, epRef: ep, current: cur } = latest.current
    if (!started.current || !it) return
    // The element knows where it is now; the last time update can be a moment behind a seek that was just made.
    const now = controller.video?.currentTime
    if (!failed.current && now !== undefined && Number.isFinite(now)) position.current = controller.switchPosition.pending ?? now
    library.saveProgress(it, position.current, length.current, ep && { ...ep, name: cur?.name, still: cur?.still })
  }

  /** Hands an MKV to the external player when Settings say so and an app can take the link; false plays it in Marquee, as the
   *  apps do when the hand-off isn't possible. The page then closes: playback continues in the other app. */
  const handOff = (next: Source, position?: number): boolean => {
    const { matroskaPlayback, externalPlayer } = settingsStore.get()
    const url = matroskaHandOff(next, matroskaPlayback, externalPlayer, detectPlatform(navigator.userAgent, navigator.maxTouchPoints), position)
    if (!url) return false
    window.location.href = url
    // A moment for the system to take the link before this page steps back to the title.
    window.setTimeout(close, 700)
    return true
  }

  const start = (next: Source, at?: number) => {
    tried.current.add(next.id)
    triedURLs.current.add(next.url)
    if (failed.current || recovery.current) setConnectingShown(true)
    setResumeElsewhere(undefined)
    let from = at
    if (at !== undefined && (started.current || controller.switchPosition.pending !== undefined)) {
      from = controller.switchPosition.begin(at)
    }
    if (from === undefined && !offeredResume.current) {
      // Resume is offered once, for the first source; switching sources keeps the position instead.
      offeredResume.current = true
      // Track Only With Your Tracking Service: the server's own resume point is ignored.
      const resume = resumePosition(saved, epRef, settingsStore.get().trackOnlyWithTracker ? undefined : next.serverPosition)
      if (resume) {
        from = resume
        // Ask Before Resuming off: the place is taken up without the question.
        if (playbackPreferences(settingsStore.get()).askToResume) setResumeAt(resume)
      }
    }
    // MKV Files set to External Player: the first source of a screen goes to the app instead, where it can be handed over.
    if (at === undefined && !started.current && handOff(next, from)) return
    startAt.current = from
    setError(null)
    setPicker(false)
    setProgress(0.04)
    setSource(next)
    setAttempt((n) => n + 1)
    setPhase((p) => (p === 'playing' ? p : 'connecting'))
    setSources((list) => (list.some((x) => x.id === next.id) ? list : [next, ...list]))
  }

  const close = () => {
    save()
    log.current?.end('closed')
    if (document.fullscreenElement) void document.exitFullscreen().catch(() => {})
    if (closeAction({ canGoBack: router.history.canGoBack(), previous: previousPath() }) === 'back') router.history.back()
    else void navigate({ to: '/title/$type/$id', params: { type, id }, replace: true })
  }

  // The sleep timer's "End of Episode or Movie": the stream has ended, so the player closes as the apps' does.
  useEffect(() => {
    return controller.onSleepEnd(close)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // A manual choice may exceed the mobile limit. Automatic retries must still respect it,
  // including when the connection changes during playback.
  const alternative = (list: Source[], current: Source | undefined, options: NextSourceOptions = {}) => {
    const limit = resolutionLimit(settingsStore.get().cellularResolutionCap, currentConnection())
    return nextSource(list, current, tried.current, { ...options, playableOnly: true, maxHeight: limit, triedURLs: triedURLs.current })
  }

  const tryAnother = () => {
    const { sources: list, source: cur } = latest.current
    const keep = recovery.current?.position ?? (started.current ? controller.currentTime() : startAt.current)
    const candidate = alternative(list, cur ?? undefined)
    log.current?.end('another')
    if (candidate) start(candidate, keep)
    else setPicker(true)
  }

  // A file the browser's own player plays without sound (an MP4 with Dolby Digital in a browser without it): the universal engine reads
  // the same file, converts the sound and carries on from the same place, so the viewer gets sound instead of a notice to pick another source.
  // `picture`: the file didn't play at all (the browser has no decoder for its picture): the engine converts that too, where it can.
  const retryWithConversion = (picture = false) => {
    const { source: cur } = latest.current
    if (!cur || controller.engine?.kind !== 'native' || controller.engine.fallback || cur.container === 'm3u8' || cur.headers || forcedUniversal.current.has(cur.id)) return false
    if (!canUseMediaEngine() || !isReadable(cur.url) || (!picture && settingsStore.get().decodeLosslessAudio === false)) return false
    forcedUniversal.current.add(cur.id)
    startAt.current = controller.switchPosition.begin(controller.currentTime())
    setAttempt((n) => n + 1)
    return true
  }

  // From a file that plays without sound: the best source left that this browser can decode, and
  // none that is marked unsupported, since another silent file would only be the same problem. The
  // picker opens when there isn't one.
  const tryWithSound = () => {
    const { sources: list, source: cur } = latest.current
    const caps = browserCapabilities()
    const candidate = alternative(list, cur ?? undefined, { best: true, prefer: (x) => hasPlayableAudio(x.audio, caps) })
    if (candidate) start(candidate, controller.currentTime())
    else setPicker(true)
  }

  // The best source of a lower resolution that plays, for a picture that's too much for the
  // connection or the device. The current source's resolution if it says one, else the picture's.
  const findLower = () => {
    const { sources: list, source: cur } = latest.current
    const height = resolutionHeight(cur?.resolution) ?? (controller.video?.videoHeight || undefined)
    if (!height) return undefined
    const caps = browserCapabilities()
    return alternative(list, cur ?? undefined, { best: true, below: height, prefer: (x) => hasPlayableAudio(x.audio, caps) })
  }

  // From a picture that stutters with no lower resolution to step down to: the next source that plays,
  // else the picker. Never one marked unsupported: that would only trade a stutter for a silence.
  const tryPlayable = () => {
    const { sources: list, source: cur } = latest.current
    const candidate = alternative(list, cur ?? undefined)
    if (candidate) start(candidate, controller.currentTime())
    else setPicker(true)
  }

  /** An add-on that refuses a request can answer with a short video saying so instead of an error. It never plays as the
   *  film: the next source is tried when fail-over is on, and the player says why otherwise. */
  const rejectSlate = () => {
    video.current?.pause()
    const { sources: list, source: cur } = latest.current
    if (recovery.current) return fail(new PlaybackError(slateStopped))
    const candidate = settingsStore.get().tryNextSourceOnFailure !== false ? alternative(list, cur ?? undefined) : undefined
    if (candidate) {
      start(candidate, startAt.current)
      controller.notify(slateTriedNext)
      return
    }
    setError(new PlaybackError(slateStopped))
    setPhase('error')
  }

  const fail = (err: PlaybackError) => {
    if (failed.current) return
    failed.current = true
    log.current?.failed(err)
    if (!started.current && !recovery.current && settingsStore.get().tryNextSourceOnFailure !== false) {
      // Nothing has played yet: move on to the next source quietly, as the apps do (Try the Next Source Automatically).
      // Sources marked unsupported are left for the viewer to choose: they'd only fail the same way, or play silent.
      const candidate = alternative(latest.current.sources, latest.current.source ?? undefined)
      if (candidate) {
        start(candidate, startAt.current)
        return
      }
    }
    // Freeze the clock before pause, teardown or a second fatal event can replace it with zero.
    if (started.current) {
      recovery.current = recoveryPoint(controller.currentTime(), controller.duration(), { position: position.current, duration: length.current })
      if (recovery.current) {
        position.current = recovery.current.position
        length.current = recovery.current.duration
      }
    }
    controller.pause()
    const point = recovery.current
    if (started.current || point) {
      setResumeElsewhere(point && alternative(latest.current.sources, latest.current.source ?? undefined) ? point.position : null)
    }
    setError(err)
    setPhase('error')
  }

  const playEpisode = (target: { season: number; number: number }) => {
    save()
    void navigate({ to: '/watch/$type/$id', params: { type, id }, search: { season: target.season, episode: target.number }, replace: true })
  }

  // Which source to open: the one named in the address, the one used last time, or the picker.
  useEffect(() => {
    performance.mark('flow:watch-start')
    const abort = new AbortController()
    const selected = recentSelection({ type, tmdbId: id, season, episode }, sourceId)
    if (selected) {
      setSources(selected.candidates)
      start(selected.picked)
      return () => abort.abort()
    }
    // Remember last source is a setting: off, Play always starts from the ranking (or the picker).
    const settings = settingsStore.get()
    const autoPick = normaliseSourceOrdering(settings.sources).autoPlayFirstSource
    const remember = settings.rememberLastSource
    const remembered = remember ? lastSources.get(key) : undefined
    // What the title page's label said Play would open when nothing is in the player's own memory: the
    // picker's record of the title, which also seeds sample data.
    const recorded = remember ? lastSourceStore.get().byTitle[key] : undefined
    const rememberedHere = reusableSource(remembered, epRef, sourceId)
    // Resolution on Cellular: on Data Saver or a slow link a remembered source taller than the cap isn't started as it is;
    // the list is searched for one under it. A source named in the address is the viewer's own choice and stands.
    const limit = resolutionLimit(settingsStore.get().cellularResolutionCap, currentConnection())
    const direct = rememberedHere && !rememberedHere.unsupported && (sourceId || !overLimit(rememberedHere.resolution, limit)) ? rememberedHere : undefined
    if (direct) {
      start(direct)
      return () => abort.abort()
    }
    void (async () => {
      if (sourceId || remembered || recorded || autoPick) {
        // Add-ons look titles up by IMDb id, which only the full detail carries.
        const full = await queryClient.ensureQueryData(q.detail(type, id)).catch(() => undefined)
        if (abort.signal.aborted) return
        const list = full ? await findSources(requestFor(full, type, epRef), { signal: abort.signal }).catch(() => []) : []
        if (abort.signal.aborted) return
        setSources(list)
        // Wait for the final ranking, even when prefetch has only part of the list.
        // A missing explicit choice should take the viewer back to the picker.
        const matched = (remembered ? matchSource(remembered.source, list) : undefined) ?? matchLastSource(recorded, list)
        const found = sourceId
          ? list.find((x) => x.id === sourceId && !x.unsupported)
          : matched && !overLimit(matched.resolution, limit)
            ? matched
            : autoPick ? alternative(list, undefined, { best: true }) : undefined
        if (found) {
          start(found)
          return
        }
      }
      setPhase('picking')
    })()
    return () => abort.abort()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // The video element: its events drive the connecting screen and the playing phase.
  useEffect(() => {
    const el = video.current
    const container = root.current
    if (!el || !container) return
    return controller.bind(el, container)
  }, [controller])

  useEffect(() => {
    const el = video.current
    if (!el || !source) return
    const generation = controller.switchPosition.attempt
    let active = true
    let awaitingClock = false
    const current = () => active && generation === controller.switchPosition.attempt
    const bump = (p: number) => () => setProgress((now) => Math.max(now, p))
    const loadstart = () => (bump(0.15)(), log.current?.step('loadstart'))
    const loadeddata = () => (bump(0.7)(), log.current?.step('data'))
    const waiting = () => log.current?.waiting(el.seeking)
    const moving = () => log.current?.playing()
    const metadata = () => {
      if (!current() || failed.current) return
      bump(0.4)()
      log.current?.step('metadata')
      // A resume point from another cut can lie past this stream's end: start from the top instead.
      const d = controller.duration()
      const { source: cur, runtime: minutes } = latest.current
      if (!started.current && cur && canBeSlate(cur.origin) && looksLikeSlate({ duration: d, listedBytes: cur.sizeBytes, expectedRuntimeMinutes: minutes })) {
        rejectSlate()
        return
      }
      if (recovery.current && !compatibleCut(recovery.current, d)) {
        fail(new PlaybackError('This source has a different or unknown running time. Choose another to keep your place.'))
        return
      }
      const at = startAt.current
      if (at && !Number.isNaN(d) && at >= d - 30) {
        controller.switchPosition.incompatible()
        controller.seekOpening(0)
        setResumeAt(null)
      }
    }
    const canplay = () => {
      if (!current()) return
      bump(0.9)()
      log.current?.step('canplay')
      if (failed.current || started.current || latest.current.resumeAt !== null || !el.paused) return
      // A stream's first seek (to where the picture begins, or to the resume point) can still be settling: WebKit says it can play
      // in the middle of it, and a play() that lands then can leave the seek unfinished for good (`seeking` stays true, the clock stays
      // still). The seek's end is the moment to start.
      if (el.seeking) {
        el.addEventListener('seeked', canplay, { once: true })
        return
      }
      el.play().catch((err: Error) => {
        // The browser wants a tap before sound: show the paused player rather than spin forever.
        if (current() && !failed.current && err.name === 'NotAllowedError') setPhase('playing')
      })
    }
    const playing = () => {
      if (!current()) return
      if (failed.current) return controller.pause()
      if (started.current) return
      // Some streams ignore the opening seek. Don't replace good progress with a different scene.
      const point = recovery.current
      if (point && (!compatibleCut(point, controller.duration()) || !Number.isFinite(el.currentTime) || Math.abs(el.currentTime - point.position) > 5)) {
        fail(new PlaybackError('This source couldn’t resume at your place. Choose another source.'))
        return
      }
      awaitingClock = !controller.switchPosition.accept(el.currentTime, generation)
      if (awaitingClock) return
      recovery.current = undefined
      position.current = el.currentTime
      length.current = controller.duration()
      started.current = true
      setProgress(1)
      setPhase('playing')
      try {
        performance.mark('flow:first-frame')
        const measure = performance.measure('flow:time-to-first-frame', performance.getEntriesByName('flow:watch-start').length ? 'flow:watch-start' : undefined, 'flow:first-frame')
        console.info(`[player] first frame after ${Math.round(measure.duration)} ms`)
      } catch {
        // Marks are a nicety.
      }
      const { source: src, epRef: ep, sources: list } = latest.current
      if (src) {
        lastSources.remember(key, src, ep)
        // The title page, Home's strips and the picker read the other record: keep the two the same.
        rememberSource({ type, tmdbId: id }, src)
      }
      // The source list for switching mid-film, fetched once the picture is moving so it doesn't
      // compete with the stream for the first seconds.
      if (src && list.length <= 1 && src.origin !== 'demo') {
        const full = queryClient.getQueryData(q.detail(type, id).queryKey)
        if (full) {
          void findSources(requestFor(full, type, ep))
            .then((found) => found.length && setSources(found.some((x) => x.id === src.id) ? found : [src, ...found]))
            .catch(() => {})
        }
      }
    }
    // Someone pausing is someone there; the stream ending on its own, or the question being asked, isn't.
    const paused = () => {
      if (started.current && !askingRef.current) binge.notePause(el.currentTime, controller.duration())
    }
    const timeupdate = () => {
      if (!current()) return
      if (awaitingClock && !el.paused && !el.seeking && !failed.current && el.readyState >= 2) playing()
      if (!started.current || failed.current || controller.switchPosition.pending !== undefined) return
      position.current = el.currentTime
      const duration = controller.duration()
      if (Number.isFinite(duration)) length.current = duration
      // The browser's own player running with sound and no picture (a codec it skips): the engine converts the picture.
      if (controller.engine?.kind === 'native') {
        const from = (playedFrom.current ??= el.currentTime)
        if (pictureMissing(el, el.currentTime - from) && retryWithConversion(true)) playedFrom.current = undefined
      }
    }
    const onError = () => {
      if (!current() || failed.current) return
      const code = el.error?.code
      if (!code || code === 1 || !el.currentSrc) return
      if (controller.engine?.recover()) return
      if ((code === 3 || code === 4) && !started.current && retryWithConversion(true)) return
      fail(new PlaybackError(controller.engine?.failureMessage ?? mediaErrorMessage(code, latest.current.source ?? undefined), `MediaError ${code}${el.error?.message ? `: ${el.error.message}` : ''}`))
    }
    // An early EOF must not run Up Next or mark the previous file as finished.
    const checkEnd = (event: Event) => {
      if (!current()) return event.stopImmediatePropagation()
      if (controller.switchPosition.pending === undefined && !cutShort(el.currentTime, controller.duration())) return
      event.stopImmediatePropagation()
      if (!failed.current) fail(new PlaybackError('The stream ended early. Try again or choose another source.'))
    }
    el.addEventListener('ended', checkEnd, true)
    const events: [string, EventListener][] = [
      ['loadstart', loadstart],
      ['loadedmetadata', metadata],
      ['loadeddata', loadeddata],
      ['canplay', canplay],
      ['playing', playing],
      ['playing', moving],
      ['waiting', waiting],
      ['timeupdate', timeupdate],
      ['pause', paused],
      ['error', onError],
    ]
    for (const [name, fn] of events) el.addEventListener(name, fn)
    return () => {
      for (const [name, fn] of events) el.removeEventListener(name, fn)
      el.removeEventListener('ended', checkEnd, true)
      active = false
      el.removeEventListener('seeked', canplay)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [source, attempt])

  // The engine for the current source; a new source or Try Again opens it afresh.
  useEffect(() => {
    const el = video.current
    if (!source || !el) return
    const abort = new AbortController()
    let engine: Engine | null = null
    let stopChapters: (() => void) | undefined
    failed.current = false
    started.current = false
    playedFrom.current = undefined
    setBlocked(false)
    setConvertFailed(false)
    const onAudioFailed = () => {
      if (abort.signal.aborted) return
      controller.refreshTracks()
      setConvertFailed(true)
    }
    const onFatal = (err: PlaybackError) => !abort.signal.aborted && fail(err)
    // A file the browser played without sound is opened again through the universal engine, which converts the sound.
    const trace = new PlaybackLog(source, el, performance.now() - pressedAt.current, startAt.current !== undefined, () => latest.current.resumeAt !== null)
    log.current = trace
    const opened = forcedUniversal.current.has(source.id) ? { ...source, engine: 'universal' as const } : source
    attachSource(el, opened, { startAt: startAt.current, signal: abort.signal, onTracks: controller.refreshTracks, onFatal, onAudioFailed })
      .then((e) => {
        if (abort.signal.aborted) return e.destroy()
        engine = e
        trace.opened(e)
        controller.setEngine(e, source)
        setBlocked(e.fallback === 'blocked')
        setRemuxing(e.kind === 'remux' || e.kind === 'universal')
        // The chapters the server lists (Jellyfin) or the file holds: the Chapters page and the scrubber's ticks show them, and
        // ones named "Opening" or "Ending" stand in when no server or service knows this episode. A file can keep its list at
        // the far end, which arrives a moment after the engine is up.
        const apply = (list: { title: string; start: number }[]) => {
          controller.setChapters(list)
          setChapterSegments(segmentsFromChapters(list, e.duration()))
        }
        if (source.chapters?.length) apply(source.chapters)
        else {
          apply(e.chapters?.() ?? [])
          stopChapters = e.onChapters?.(apply)
        }
      })
      .catch((err: Error) => {
        if (abort.signal.aborted || err.name === 'AbortError') return
        onFatal(err instanceof PlaybackError ? err : new PlaybackError(err.message || 'This source couldn’t be opened. Pick another source.'))
      })
    return () => {
      trace.end('left')
      abort.abort()
      stopChapters?.()
      engine?.destroy()
      controller.setEngine(null, null)
      setChapterSegments([])
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [source, attempt])

  // A source that fails gives way to the next one (see `fail`), but one that says nothing never fails: it held the screen until the
  // viewer gave up. Twice at most, since a slow connection makes every source slow. One that has begun to arrive is left to it.
  useEffect(() => {
    const el = video.current
    if (!source || !el || source.origin === 'demo') return
    let active = true
    const silent = () => active && !started.current && !failed.current && !recovery.current && el.readyState === 0 && latest.current.phase === 'connecting' && latest.current.resumeAt === null
    const timer = setTimeout(() => {
      if (!silent() || silentSwitches.current >= 2 || settingsStore.get().tryNextSourceOnFailure === false) return
      void (async () => {
        let list = latest.current.sources
        // Started from memory: the others haven't been looked up yet.
        const full = queryClient.getQueryData(q.detail(type, id).queryKey)
        if (list.length <= 1 && full) list = await findSources(requestFor(full, type, epRef)).catch(() => list)
        const candidate = silent() ? alternative(list, source) : undefined
        if (!candidate) return
        silentSwitches.current++
        log.current?.end('timeout')
        setSources(list)
        start(candidate, startAt.current)
        controller.notify('That source wasn’t answering, so Marquee is trying the next one.')
      })()
    }, silentAfter)
    return () => {
      active = false
      clearTimeout(timer)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [source, attempt])

  // What can be skipped: the server the file plays from, then IntroDB and PublicMetaDB if they have keys, then
  // the file's chapters. Asked as soon as the source is known, so an intro at the very start has its button.
  // Sample data has its own, set once the length is known. No answer means no button.
  const ready = !!detail && !isPlaceholderData
  const playing = phase === 'playing'
  useEffect(() => {
    setLooked((now) => (now.length ? [] : now))
    if (!source || !detail || !ready || source.origin === 'demo') return
    const abort = new AbortController()
    const { servers, introDBKey, publicMetaDBKey } = settingsStore.get()
    void lookupSegments({ source, request: requestFor(detail, type, epRef), servers, introDBKey, publicMetaDBKey, signal: abort.signal }).then((found) => {
      if (!abort.signal.aborted) setLooked(found)
    })
    return () => abort.abort()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [source?.id, ready])
  useEffect(() => {
    if (source?.origin === 'demo' && playing) setLooked(demoSegments(controller.duration()))
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [source?.id, playing])
  useEffect(() => {
    controller.setSegments(looked.length ? looked : chapterSegments)
  }, [controller, looked, chapterSegments])

  // Any sign of someone there starts the count of unattended episodes again.
  useEffect(() => {
    const container = root.current
    const there = () => binge.noteInteraction()
    container?.addEventListener('pointerdown', there)
    window.addEventListener('keydown', there)
    return () => {
      container?.removeEventListener('pointerdown', there)
      window.removeEventListener('keydown', there)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // Progress: every ten seconds while playing, on pause, when the page goes away and on close.
  useEffect(() => {
    if (phase !== 'playing') return
    const el = video.current!
    const timer = setInterval(() => !el.paused && save(), 10_000)
    const onHide = () => document.visibilityState === 'hidden' && save()
    el.addEventListener('pause', save)
    window.addEventListener('pagehide', save)
    document.addEventListener('visibilitychange', onHide)
    return () => {
      clearInterval(timer)
      el.removeEventListener('pause', save)
      window.removeEventListener('pagehide', save)
      document.removeEventListener('visibilitychange', onHide)
      save()
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [phase === 'playing'])

  // Trakt, for a viewer signed in to it. Declared after the progress effect so a close saves progress first.
  useTraktScrobble(video, phase === 'playing', () => {
    const { item: it, epRef: ep } = latest.current
    return started.current && it ? { item: it, episode: ep, position: position.current, duration: length.current } : null
  })

  // The media server the file comes from, told what plays so its Continue Watching and watched mark follow.
  useServerReport(video, phase === 'playing', source, () => (started.current ? { position: position.current, duration: length.current } : null))

  // The tab's title, and the system's Now Playing (lock screen, media keys, Control Centre).
  usePageTitle(title && epRef ? `${title} · S${epRef.season} E${epRef.episode}` : title)

  useEffect(() => {
    if (!('mediaSession' in navigator) || !item) return
    const session = navigator.mediaSession
    const art = [
      item.backdrop && { src: imageURL(item.backdrop, 780)!, sizes: '780x439', type: 'image/jpeg' },
      item.poster && { src: imageURL(item.poster, 342)!, sizes: '342x513', type: 'image/jpeg' },
    ].filter(Boolean) as MediaImage[]
    session.metadata = new MediaMetadata({ title: current?.name ?? item.title, artist: epRef ? `${item.title} · S${epRef.season} E${epRef.episode}` : (item.year ? String(item.year) : ''), album: 'Marquee', artwork: art })
    const el = video.current!
    const position = () => {
      const d = controller.duration()
      if (Number.isNaN(d)) return
      try {
        session.setPositionState({ duration: d, position: Math.min(d, el.currentTime), playbackRate: el.playbackRate })
      } catch {
        // Some browsers reject a position state mid-seek.
      }
    }
    // The media keys count as someone being there.
    const handlers: [MediaSessionAction, MediaSessionActionHandler | null][] = [
      ['play', () => controller.play()],
      ['pause', () => controller.pause()],
      ['seekbackward', (d) => (binge.noteInteraction(), controller.seekBy(-(d.seekOffset ?? playbackPreferences(settingsStore.get()).seekBack)))],
      ['seekforward', (d) => (binge.noteInteraction(), controller.seekBy(d.seekOffset ?? playbackPreferences(settingsStore.get()).seekForward))],
      ['seekto', (d) => d.seekTime !== undefined && (binge.noteInteraction(), controller.seekTo(d.seekTime))],
      ['nexttrack', next ? () => (binge.noteInteraction(), playEpisode(next)) : null],
    ]
    for (const [action, handler] of handlers) {
      try {
        session.setActionHandler(action, handler)
      } catch {
        // Not every browser knows every action.
      }
    }
    const events = ['loadedmetadata', 'seeked', 'ratechange', 'play', 'pause']
    for (const e of events) el.addEventListener(e, position)
    return () => {
      for (const e of events) el.removeEventListener(e, position)
      for (const [action] of handlers) {
        try {
          session.setActionHandler(action, null)
        } catch {
          // As above.
        }
      }
      session.metadata = null
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item?.id, item?.backdrop, current?.name, next?.id])

  // The X key: hold for 2× speed.
  const xKey = useRef(0)
  const xHeld = useRef(false)

  // Keyboard, as in the apps and the usual web players.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey) return
      if (picker) return
      const target = e.target as HTMLElement
      if (target.closest('input, textarea, select, [contenteditable="true"]') && e.key !== 'Escape') return
      const { phase: now } = latest.current
      if (now !== 'playing') {
        // The picker handles its own Escape; elsewhere it leaves the player.
        if (e.key === 'Escape' && !picker) close()
        return
      }
      const c = controller
      const el = c.video
      if (!el) return
      const key = e.key.length === 1 ? e.key.toLowerCase() : e.key
      // Hidden controls can't take focus: Tab brings them back first, and then moves to the first one (Shift-Tab, the
      // last). They stay inert until the screen draws them shown, so the browser's own Tab, taken in the same keypress,
      // would skip past them (Firefox does); the move is made once they can hold focus.
      if (key === 'Tab') {
        const hidden = !c.controlsShowing
        c.poke()
        if (hidden) {
          e.preventDefault()
          const backwards = e.shiftKey
          requestAnimationFrame(() =>
            requestAnimationFrame(() => {
              const live = c.root?.querySelectorAll<HTMLElement>('[data-visible] :is(button, [href], [tabindex]):not([disabled], [tabindex="-1"])')
              const pick = live && live.length ? live[backwards ? live.length - 1 : 0] : undefined
              pick?.focus()
            }),
          )
        }
        return
      }
      if (askingRef.current) {
        // "Are You Still Watching?" takes the keys: its buttons answer, and Escape stops.
        if (key === 'Escape') {
          e.preventDefault()
          close()
        }
        return
      }
      switch (key) {
        case ' ':
        case 'k':
          // Space on a focused button presses that button instead.
          if (key === ' ' && target.tagName === 'BUTTON') return
          c.togglePlay()
          c.flash(el.paused ? 'pause' : 'play')
          break
        case 'ArrowLeft':
        case 'j':
          c.skip(-1)
          c.poke()
          c.peek(c.currentTime())
          break
        case 'ArrowRight':
        case 'l':
          c.skip(1)
          c.poke()
          c.peek(c.currentTime())
          break
        case 'ArrowUp':
        case 'ArrowDown': {
          const level = Math.round(((el.muted ? 0 : el.volume) + (key === 'ArrowUp' ? 0.1 : -0.1)) * 100) / 100
          c.setVolume(level)
          const v = Math.round(Math.min(1, Math.max(0, level)) * 100)
          c.flash(v === 0 ? 'mute' : 'volume', `${v}%`)
          break
        }
        case 's':
        case 'Enter':
          // Skip what the button on screen skips (or play the next episode, when its card is up). On a focused
          // control, Enter presses that control instead; with nothing to skip the key is left alone.
          if (key === 'Enter' && target.closest('button, a, summary')) return
          if (!c.skipNow()) return
          break
        case 'm':
          c.toggleMute()
          c.flash(el.muted ? 'mute' : 'volume', el.muted ? 'Muted' : `${Math.round(el.volume * 100)}%`)
          break
        case 'f':
          c.toggleFullscreen()
          break
        case 'c':
          c.toggleSubtitles()
          break
        case 'w':
          c.replayWithSubtitles()
          break
        case 'x':
          // Hold X to play at 2× for as long as the key is down.
          if (!e.repeat && !xHeld.current) xKey.current = window.setTimeout(() => ((xKey.current = 0), (xHeld.current = c.holdFast(true))), holdKeyMs)
          break
        case 'i':
          c.toggleInfo()
          break
        case 'Escape':
          if (c.get().panel) c.setPanel(null)
          else if (picker) setPicker(false)
          else close()
          break
        case ',':
          c.step(-1)
          break
        case '.':
          c.step(1)
          break
        default:
          if (/^[0-9]$/.test(key)) {
            const d = c.duration()
            if (!Number.isNaN(d)) {
              c.seekTo((d * Number(key)) / 10)
              c.poke()
              c.peek(c.currentTime())
            }
            break
          }
          return
      }
      e.preventDefault()
    }
    const letGo = (e: KeyboardEvent) => {
      if (e.key.toLowerCase() !== 'x') return
      if (xKey.current) {
        clearTimeout(xKey.current)
        xKey.current = 0
      } else if (xHeld.current) {
        xHeld.current = false
        controller.holdFast(false)
      }
    }
    const letGoAll = () => {
      clearTimeout(xKey.current)
      xKey.current = 0
      xHeld.current = false
      controller.holdFast(false)
    }
    window.addEventListener('keydown', onKey)
    window.addEventListener('keyup', letGo)
    window.addEventListener('blur', letGoAll)
    return () => {
      clearTimeout(xKey.current)
      window.removeEventListener('keydown', onKey)
      window.removeEventListener('keyup', letGo)
      window.removeEventListener('blur', letGoAll)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [picker])

  // A suggested film's page; this one's place is saved first.
  const openSuggestion = (film: MediaItem) => {
    save()
    void navigate({ to: '/title/$type/$id', params: { type: film.type, id: film.id }, replace: true })
  }

  const answerResume = (resume: boolean) => {
    setResumeAt(null)
    if (!resume) controller.seekTo(0)
    controller.play()
  }

  const request = detail && !isPlaceholderData ? requestFor(detail, type, epRef) : undefined
  const showPicker = (phase === 'picking' || picker) && request

  return (
    <>
      <video
        ref={video}
        className={s.video}
        style={{ objectFit: fit }}
        playsInline
        preload="auto"
        aria-label={title}
      />
      {phase === 'playing' && (
        <>
          <TapLayer controller={controller} />
          <SubtitleOverlay controller={controller} />
          <PictureSubtitles controller={controller} />
          <Buffering controller={controller} />
          <Notes controller={controller} />
          <Controls
            controller={controller}
            title={title}
            line={line}
            onClose={close}
            sources={sources}
            source={source}
            onPickSource={(x) => start(x, controller.currentTime())}
            onMoreSources={() => setPicker(true)}
            episodes={epRef ? { season: epRef.season, current: epRef.episode, list: seasonEpisodes, onPick: playEpisode, fallbackStill: item?.backdrop } : undefined}
          />
          {(blocked || convertFailed || remuxing) && (
            <NoSoundNotice key={`${source?.id}#${attempt}`} controller={controller} source={source} conversionFailed={convertFailed} onSilent={() => (retryWithConversion() ? undefined : lastSources.forget(key))} onTryAnother={tryWithSound} onShowing={setNoSoundUp} />
          )}
          <StruggleNotice
            key={`${source?.id}#${attempt}`}
            controller={controller}
            titleKey={key}
            sources={sources}
            findLower={findLower}
            suppressed={noSoundUp}
            onSwitch={(x) => start(x, controller.currentTime())}
            onTryAnother={tryPlayable}
          />
          {infoOpen && <PlaybackInfo controller={controller} source={source} />}
          <Skip controller={controller} hasNext={!!next} onNext={advance} hidesCredits={!!creditsScenes} />
          {type === 'movie' && <FilmExtras controller={controller} film={ready ? detail : undefined} scenes={creditsScenes} short={source?.origin === 'demo'} onOpen={openSuggestion} onClose={close} />}
          {next && !asking && <UpNext key={next.id} controller={controller} next={next} autoplay={autoplayNext} fallbackStill={item?.backdrop} onPlay={advance} />}
          <FeedbackFlash controller={controller} />
          {asking && next && <StillWatchingPrompt next={next} onKeepWatching={keepWatching} onStop={close} />}
        </>
      )}
      {connectingShown && phase !== 'error' && (
        <ConnectingView
          backdrop={item?.backdrop}
          logo={detail?.logo}
          title={title}
          line={line}
          print={
            phase === 'connecting' || phase === 'playing'
              ? [source?.provider ? `From ${source.provider}` : '', source?.resolution ?? '', ...(source?.hdr ?? [])].filter(Boolean)
              : [phase === 'finding' ? 'Finding a source' : 'Choose a source']
          }
          sourceKey={source ? `${source.id}#${attempt}` : undefined}
          progress={!showProgress ? undefined : phase === 'connecting' || phase === 'playing' ? progress : phase === 'finding' ? 'idle' : undefined}
          resumeAt={resumeAt}
          leaving={phase === 'playing'}
          onResume={() => answerResume(true)}
          onStartOver={() => answerResume(false)}
          onTryAnother={tryAnother}
          onClose={close}
          onGone={() => setConnectingShown(false)}
        />
      )}
      {phase === 'error' && error && (
        <ErrorView
          message={error.message}
          detail={error.detail}
          resumeElsewhere={resumeElsewhere}
          onTryAnother={resumeElsewhere === null ? () => setPicker(true) : tryAnother}
          onRetry={() => {
            if (!source) return setPhase('picking')
            setConnectingShown(true)
            start(source, recovery.current?.position ?? (started.current ? position.current : startAt.current))
          }}
          onClose={close}
        />
      )}
      {showPicker && (
        <SourcePicker
          request={request}
          onPick={(x, candidates) => {
            setSources(candidates)
            start(x, recovery.current?.position ?? (started.current && !failed.current ? controller.currentTime() : undefined))
          }}
          onClose={() => (phase === 'picking' ? close() : setPicker(false))}
        />
      )}
    </>
  )
}
