/* One object per player that owns the <video>, the engine and the state the controls show.
   Components subscribe to the slices they draw (usePlayer), so a volume change re-renders the
   volume capsule and nothing else. The playback clock isn't state at all: the scrubber reads the
   element on each animation frame. */

import { SeekLanding } from './seekLanding'
import { SwitchPosition } from './switchPosition'
import { useSyncExternalStore } from 'react'
import type { Source } from '../../lib/sources'
import { settingsStore } from '../../lib/store/settings'
import { rotateForFullscreen } from './orientation'
import { learn, planFor } from '../../lib/subtitles/reach'
import { credentialsOf, normaliseSubtitleOptions, usableProviders } from '../../lib/subtitles/options'
import type { ProviderOutcome, SearchOutcome } from '../../lib/subtitles/search'
import { providerNames, SubtitleError, type Credentials, type ProviderId, type SubtitleQuery, type SubtitleResult } from '../../lib/subtitles/types'
import type { AssHandle } from './ass'
import { ownTracks, type Engine, type PictureSource, type Track } from './engine'
import type { ClearKind, Clearance } from './clearance'
import { animeRule, audioLanguagesFor, decideSubtitle, isAnime, isForced, pickAudio, pickSubtitle, releaseLanguage, trackLanguage, type TitleChoice } from './languages'
import { detectPlatform, launchURL, streamLink, externalPlayerTitle, type ExternalPlayerId } from './externalPlayers'
import { planReplay, replayDone, replaySeconds } from './replay'
import { playbackPreferences, remembersChoices } from './preferences'
import { prefs, titleChoices } from './session'
import type { Chapter, SkipSegment } from './segments'
import { sleepDoneNotice, sleepSetNotice, sleepTimer, type SleepChoice } from './sleepTimer'
import { clampDelay, idleSync, rememberDelay, rememberedDelay, syncMoved, syncProblems, type SyncState } from './subtitleDelay'
import { parseSubtitles, type SubtitleFormat } from './subtitles'
import { canBoost, clampBoost, VolumeBoost } from './volumeBoost'
import { ScreenAwake, wantsWakeLock } from './wakeLock'

export type Panel = 'options' | 'tracks' | 'episodes' | null

/** A subtitle track as the options panel lists it: one from the file or its source, or one downloaded from a service. */
export type SubtitleTrack = Track & { online?: boolean; hearingImpaired?: boolean }

/** Which title is playing, as the subtitle services want to be asked about it. */
export interface TitleInfo {
  type: 'movie' | 'show'
  tmdbId: number
  imdbId?: string
  season?: number
  episode?: number
  genres: number[]
  /** The language it was made in; with the Animation genre this is what makes a title anime. */
  original?: string
}

/** What a search needs, or why it can't be made. */
export type SubtitleSearchPlan = { query: SubtitleQuery; credentials: Credentials; enabled: ProviderId[]; preferSDH: boolean } | { problem: 'title' | 'services' }

interface OnlineEntry {
  info: SubtitleTrack
  result: SubtitleResult
  track: TextTrack
}

export type FeedbackIcon = 'play' | 'pause' | 'back10' | 'forward10' | 'volume' | 'mute' | 'subtitles' | 'fullscreen' | 'exitFullscreen'

export interface Feedback {
  id: number
  icon: FeedbackIcon
  text?: string
  /** The seconds a back or forward skip moved, for the number inside its arrow (Settings → Skip Back, Skip Forward). Ten when absent. */
  seconds?: number
  /** Double-tap skips flash at the side that was tapped, as in the apps. */
  side?: 'left' | 'right'
}

export interface PlayerState {
  paused: boolean
  waiting: boolean
  muted: boolean
  volume: number
  rate: number
  audio: Track[]
  audioId?: string
  /** The engine can't list or switch this file's audio tracks (see Engine.audio). */
  audioFixed: boolean
  /** Counts the engines the player has opened, so stale engine state isn't kept for the next. */
  engineSeq: number
  /** The file plays in the browser's own player because its host blocks web pages: Marquee can't see
   *  or pick its audio. */
  blocked: boolean
  /** With `blocked`: why the stream proxy couldn't open the file, when one was tried. */
  proxyError?: string
  subtitles: SubtitleTrack[]
  subtitleId: string | null
  /** The track whose cues the overlay draws. */
  subtitleTrack: TextTrack | null
  controls: boolean
  panel: Panel
  /** The options panel is on a page that changes the subtitles on screen, and clears the way for them: Subtitle Style (the
   *  overlay also shows a sample line) or Subtitle Delay (the real line, moving). */
  styling: 'style' | 'delay' | null
  /** The Playback Info card is up (I, or Options). */
  info: boolean
  fit: 'contain' | 'cover'
  fullscreen: boolean
  pip: boolean
  /** Safari's small window, or iPhone's own full screen, shows the picture: only the video goes there, so the system draws the
   *  subtitles and the page's own wait. */
  systemDraws: boolean
  /** How the picture can go to another screen here: AirPlay in Safari, Remote Playback (Cast) in Chrome. */
  cast: 'airplay' | 'remote' | null
  /** What can be skipped in this stream (an intro, a recap, the credits), in time order; empty until a
   *  server, a service or the file's chapters say. */
  segments: SkipSegment[]
  /** The stream's chapters in time order, from the server (Jellyfin) or the file; empty when it has none. */
  chapters: Chapter[]
  /** The picture subtitles (PGS, VobSub) being drawn, when the chosen subtitle track is one. */
  picture: PictureSource | null
  /** The Up Next card (or Because You Watched) is on screen, so the Skip button leaves that corner to it. */
  upNext: boolean
  /** The sleep timer: minutes, or "end" for the end of this episode or film. */
  sleep: SleepChoice | null
  /** Playing at double speed while a finger or a key is held. */
  fast: boolean
  /** Seconds the subtitles Marquee draws are shifted by (positive is later), kept per title for this visit. */
  subtitleDelay: number
  /** Volume Boost can be offered: this stream goes through Web Audio without being silenced (see volumeBoost.ts). */
  boostable: boolean
  /** Subtitle auto-sync: listening to the soundtrack, and how the last try went. */
  sync: SyncState
}

const hideAfter = 3000

/** iPhone and iPad ignore `volume` (the hardware buttons own it), so they get mute only. */
export const volumeSettable = (() => {
  try {
    const probe = document.createElement('audio')
    probe.volume = 0.5
    return probe.volume === 0.5
  } catch {
    return true
  }
})()

type WebKitVideo = HTMLVideoElement & {
  webkitShowPlaybackTargetPicker?: () => void
  webkitEnterFullscreen?: () => void
  webkitSupportsPresentationMode?: (mode: string) => boolean
  webkitSetPresentationMode?: (mode: string) => void
  webkitPresentationMode?: string
  remote?: { watchAvailability(cb: (available: boolean) => void): Promise<number>; cancelWatchAvailability(id?: number): Promise<void>; prompt(): Promise<void> }
}
type WebKitElement = HTMLElement & { webkitRequestFullscreen?: () => void }
type WebKitDocument = Document & { webkitFullscreenElement?: Element | null; webkitExitFullscreen?: () => void }

export class PlayerController {
  readonly switchPosition = new SwitchPosition()
  private landing = new SeekLanding()
  video: HTMLVideoElement | null = null
  root: HTMLElement | null = null
  engine: Engine | null = null
  source: Source | null = null
  /** True while a finger or pointer holds the scrubber: the controls stay up. */
  scrubbing = false
  /** True while the pointer rests on a control. */
  hovering = false

  private state: PlayerState = {
    paused: true,
    waiting: false,
    muted: false,
    volume: 1,
    rate: 1,
    audio: [],
    audioFixed: false,
    engineSeq: 0,
    blocked: false,
    subtitles: [],
    subtitleId: null,
    subtitleTrack: null,
    controls: true,
    panel: null,
    styling: null,
    info: false,
    fit: 'contain',
    fullscreen: false,
    pip: false,
    systemDraws: false,
    cast: null,
    segments: [],
    chapters: [],
    picture: null,
    upNext: false,
    sleep: null,
    fast: false,
    subtitleDelay: 0,
    boostable: false,
    sync: idleSync,
  }
  private listeners = new Set<() => void>()
  private feedbackListeners = new Set<(f: Feedback) => void>()
  private peekListeners = new Set<(time: number) => void>()
  private noticeListeners = new Set<(text: string) => void>()
  private sleepEndListeners = new Set<() => void>()
  /** The sleep timer is fading the sound: the volume it fades from. */
  private fade: { base: number } | null = null
  /** The speed to go back to when a hold for double speed lets go. */
  private held: number | null = null
  /** The video ended while the sleep timer was set to end with it, so nothing may carry on to the next episode. */
  private endedBySleep = false
  /** What What Did They Say? turned on, until it turns it off again. */
  private replay: { id: string; until: number; startedAt: number; last: string | null; timer: number } | null = null
  private boost: VolumeBoost | null = null
  private syncing: AbortController | null = null
  private hideTimer = 0
  private previewTimer = 0
  private previewAt = 0
  private feedbackId = 0
  private subtitleToken = 0
  private lastSubtitle: string | null = null
  private external = new Map<string, TextTrack>()
  /** The audio choice has been made for this stream. Subtitles aren't: they follow the audio, so
   *  they're worked out again whenever the tracks change, until the viewer picks by hand. */
  private applied = { audio: false }
  private manual = { audio: false, subtitles: false }
  // Track IDs change with the file. Keep languages and Off for this viewing even when persistence is off.
  private viewingChoice: TitleChoice = {}
  /** The title the stream belongs to (a show counts once), for remembering picks, and its original
   *  language, for "Original Language" in Settings. */
  private context: { key?: string; original?: string } = {}
  /** The title as the subtitle services know it, and whether it is anime (Anime Audio applies to those). */
  private title: TitleInfo | null = null
  private anime = false
  /** Subtitles downloaded from a service for this title. They outlive a change of source (the viewer chose them),
   *  not a change of title. */
  private online = new Map<string, OnlineEntry>()
  private onlineCount = 0
  /** The text of ASS tracks, kept for libass when Keep Original ASS Styling is on. */
  private scripts = new Map<string, string>()
  private ass: AssHandle | null = null
  private lastSearch: { key: string; outcome: Promise<SearchOutcome> } | null = null
  /** The automatic search for a title whose file lacks the subtitles Settings ask for: which languages, when it
   *  starts, and whether it has run (it runs once for each). */
  private autoSearch = { key: '', timer: 0, ran: false }

  get = () => this.state
  subscribe = (listener: () => void) => {
    this.listeners.add(listener)
    return () => void this.listeners.delete(listener)
  }
  private set(patch: Partial<PlayerState>) {
    let changed = false
    for (const key in patch) if (patch[key as keyof PlayerState] !== this.state[key as keyof PlayerState]) changed = true
    if (!changed) return
    this.state = { ...this.state, ...patch }
    this.listeners.forEach((l) => l())
  }

  // MARK: Wiring

  bind(video: HTMLVideoElement, root: HTMLElement): () => void {
    this.video = video
    this.root = root
    const saved = prefs.get()
    if (volumeSettable) video.volume = Math.min(1, Math.max(0, saved.volume))
    video.muted = saved.muted
    const v = video as WebKitVideo
    const sync = () => this.set({ paused: video.paused, muted: video.muted, volume: video.volume, rate: video.playbackRate })
    const onPlay = () => {
      sync()
      this.scheduleHide()
    }
    const onPause = () => {
      sync()
      this.showControls(false)
    }
    const waiting = () => this.set({ waiting: true })
    const going = () => this.set({ waiting: false })
    const pip = () => {
      this.set({ pip: document.pictureInPictureElement === video || v.webkitPresentationMode === 'picture-in-picture' })
      this.handOverSubtitles()
    }
    const appleFullscreen = (on: boolean) => () => {
      this.set({ fullscreen: on })
      this.handOverSubtitles(on)
    }
    const fullscreen = () => {
      const d = document as WebKitDocument
      const full = !!(d.fullscreenElement ?? d.webkitFullscreenElement)
      this.set({ fullscreen: full })
      rotateForFullscreen(full, settingsStore.get().autoRotate !== false)
    }
    const airplay = (e: Event) => this.set({ cast: (e as Event & { availability?: string }).availability === 'available' ? 'airplay' : null })
    // The screen stays awake while the picture plays and the page shows.
    const awake = new ScreenAwake()
    const keepAwake = () => void awake.update(wantsWakeLock({ paused: video.paused, ended: video.ended, hidden: document.hidden }))
    const ended = () => {
      if (sleepTimer.choice === 'end') {
        // "End of Episode or Movie": this one finishes, and nothing starts after it.
        this.endedBySleep = true
        sleepTimer.clear()
        this.sleepEndListeners.forEach((l) => l())
      }
    }
    this.landing.forget()
    const landed = () => {
      const again = this.landing.look({ time: video.currentTime, seeking: video.seeking, rate: video.playbackRate }, performance.now())
      if (again !== null) this.seekOpening(again)
    }
    const events: [EventTarget, string, EventListener][] = [
      [video, 'seeked', landed],
      [video, 'timeupdate', landed],
      // Another file: what was asked of the last one means nothing here.
      [video, 'loadstart', () => this.landing.forget()],
      [video, 'play', onPlay],
      [video, 'play', keepAwake],
      [video, 'pause', keepAwake],
      [video, 'ended', keepAwake],
      [video, 'ended', ended],
      [video, 'play', () => this.boost?.resume()],
      [document, 'visibilitychange', keepAwake],
      [video, 'pause', onPause],
      [video, 'volumechange', sync],
      [video, 'ratechange', sync],
      [video, 'waiting', waiting],
      [video, 'seeking', waiting],
      [video, 'playing', going],
      [video, 'seeked', going],
      [video, 'canplay', going],
      [video, 'enterpictureinpicture', pip],
      [video, 'leavepictureinpicture', pip],
      [video, 'webkitpresentationmodechanged', pip],
      [video, 'webkitplaybacktargetavailabilitychanged', airplay],
      [video, 'webkitbeginfullscreen', appleFullscreen(true)],
      [video, 'webkitendfullscreen', appleFullscreen(false)],
      [document, 'fullscreenchange', fullscreen],
      [document, 'webkitfullscreenchange', fullscreen],
    ]
    for (const [target, name, fn] of events) target.addEventListener(name, fn)
    let watch: number | undefined
    if (!('WebKitPlaybackTargetAvailabilityEvent' in window) && v.remote) {
      v.remote
        .watchAvailability((available) => this.set({ cast: available ? 'remote' : null }))
        .then((id) => (watch = id))
        .catch(() => {})
    }
    sync()

    // The sleep timer is the player's, not this episode's: it is looked at once a second, here.
    this.endedBySleep = false
    if (sleepTimer.choice === 'end') sleepTimer.clear()
    this.set({ sleep: sleepTimer.choice })
    const offSleep = sleepTimer.subscribe(() => this.set({ sleep: sleepTimer.choice }))
    const sleepClock = window.setInterval(() => this.tickSleep(), 1000)
    this.boost = new VolumeBoost(video)
    // Web Audio starts only after a tap or key press, so a boost that couldn't start with the stream does at the next.
    const retryBoost = () => void this.applyBoost(false)
    window.addEventListener('pointerdown', retryBoost, true)
    window.addEventListener('keydown', retryBoost, true)
    keepAwake()
    return () => {
      for (const [target, name, fn] of events) target.removeEventListener(name, fn)
      if (watch !== undefined) v.remote?.cancelWatchAvailability(watch).catch(() => {})
      clearTimeout(this.hideTimer)
      clearTimeout(this.previewTimer)
      clearInterval(sleepClock)
      offSleep()
      window.removeEventListener('pointerdown', retryBoost, true)
      window.removeEventListener('keydown', retryBoost, true)
      this.endReplay()
      this.holdFast(false)
      void awake.release()
      this.cancelAutoSearch()
      this.cancelSync()
      this.stopAss()
    }
  }

  setEngine(engine: Engine | null, source: Source | null) {
    this.engine = engine
    this.source = source
    this.applied = { audio: false }
    this.manual = { audio: false, subtitles: false }
    for (const track of this.external.values()) track.mode = 'disabled'
    for (const { track } of this.online.values()) track.mode = 'disabled'
    this.external.clear()
    this.scripts.clear()
    this.stopAss()
    this.cancelAutoSearch()
    this.autoSearch = { key: '', timer: 0, ran: false }
    this.subtitleToken++
    this.endReplay()
    this.set({ engineSeq: this.state.engineSeq + 1, audio: [], audioId: undefined, audioFixed: false, blocked: engine?.fallback === 'blocked', proxyError: engine?.proxyError, subtitles: [], subtitleId: null, subtitleTrack: null, picture: null, chapters: [] })
    if (engine) this.refreshTracks()
    this.set({ boostable: !!engine && !!source && !!this.boost?.supported && canBoost({ engine: engine.kind, blocked: engine.fallback === 'blocked', url: source.url, origin: location.origin }) })
    void this.applyBoost(false)
  }

  /** Which title is playing. The original language can arrive after the tracks do (the details are
   *  still loading), so the choice is made again then, unless the viewer has already picked. */
  setContext(key: string, original?: string) {
    const late = original !== this.context.original
    this.context = { key, original }
    this.set({ subtitleDelay: rememberedDelay(key, settingsStore.get().defaultSubtitleOffset) })
    if (late && this.engine && !this.manual.audio) {
      this.applied = { audio: false }
      this.applyPreferences()
    }
  }

  /** Which title is playing. A different one drops the subtitles downloaded for the last. */
  setTitle(title: TitleInfo) {
    const before = this.title
    const same = before && before.type === title.type && before.tmdbId === title.tmdbId && before.season === title.season && before.episode === title.episode
    if (before && !same) this.forgetOnline()
    this.title = title
    const anime = isAnime(title.genres, title.original ?? this.context.original)
    const changed = anime !== this.anime
    this.anime = anime
    // Anime Audio decides the audio and subtitles, so a title found to be anime after the tracks came is worked out again.
    if (changed && this.engine && !this.manual.audio) {
      this.applied = { audio: false }
      this.applyPreferences()
    }
  }

  private forgetOnline() {
    for (const { track } of this.online.values()) track.mode = 'disabled'
    this.online.clear()
    this.lastSearch = null
  }

  refreshTracks = () => {
    const engine = this.engine
    if (!engine) return
    const { tracks: audio, selected, cannotSwitch } = engine.audio()
    const inside = engine.subtitles().map((t) => ({ ...t, id: `in:${t.id}` }))
    const outside = (this.source?.subtitles ?? []).map((s, i): Track => ({ id: `ext:${i}`, label: s.label, language: s.language }))
    const downloaded = [...this.online.values()].map((o) => o.info)
    this.set({ audio, audioId: selected, audioFixed: !!cannotSwitch, subtitles: [...inside, ...outside, ...downloaded] })
    this.applyPreferences()
  }

  /** Whether a hand-picked track is kept for this title: always for a film, for a show unless Remember Tracks for Each Show is off. */
  private remembers = (): boolean => !!this.context.key && remembersChoices(this.context.key, settingsStore.get().rememberTracksPerShow)

  /** Audio and subtitles for the start: the viewer's pick for this title if there is one, else
   *  Settings → Playback (see languages.ts). Runs as tracks appear, since some engines list them late. */
  private applyPreferences() {
    const { audio, audioId, subtitles } = this.state
    const settings = settingsStore.get()
    const options = normaliseSubtitleOptions(settings.subtitleOptions)
    // Anime Audio: Sub tries Japanese audio first and always shows subtitles; Dub shows none.
    const rule = animeRule(this.anime, options.animeAudio)
    const choice = { ...(this.remembers() ? titleChoices.get(this.context.key!) : undefined), ...this.viewingChoice }
    let heard = audio.find((t) => t.id === audioId)
    if (!this.applied.audio && !this.manual.audio && audio.length > 0) {
      this.applied.audio = true
      const wanted = pickAudio(audio, { languages: audioLanguagesFor(settings.audioLanguages, rule), original: this.context.original, choice })
      if (wanted && wanted.id !== audioId) {
        void this.selectAudio(wanted.id, false)
        heard = wanted
      }
    }
    if (this.manual.subtitles) return
    const audioLanguage = (heard && trackLanguage(heard)) ?? releaseLanguage(this.source?.languages)
    const decision = decideSubtitle(subtitles, { audioLanguage, originalLanguage: this.context.original, preferences: { subtitleLanguages: settings.subtitleLanguages, subtitleMode: settings.subtitleMode, subtitleType: options.type }, choice, anime: rule })
    const pick = decision.kind === 'track' ? decision.track : decision.kind === 'search' ? decision.fallback : null
    if ((pick?.id ?? null) !== this.state.subtitleId) void this.selectSubtitle(pick?.id ?? null, false)
    // The file has none of the subtitles Settings ask for: look online, once the tracks have settled.
    if (decision.kind === 'search') this.scheduleAutoSearch(decision.languages)
    else this.cancelAutoSearch()
  }

  // MARK: Transport

  currentTime = () => this.video?.currentTime ?? 0
  duration = () => {
    const d = this.engine?.duration() ?? this.video?.duration ?? Number.NaN
    return Number.isFinite(d) && d > 0 ? d : Number.NaN
  }

  play() {
    const video = this.video
    if (!video) return
    video.play().catch((error: Error) => {
      // Autoplay with sound needs a tap first when the page opened straight on the player.
      if (error.name === 'NotAllowedError') this.set({ paused: true })
    })
  }
  pause = () => this.video?.pause()
  togglePlay = () => (this.video?.paused ? this.play() : this.pause())

  seekTo = (time: number) => {
    const d = this.duration()
    const target = Math.max(0, Number.isNaN(d) ? time : Math.min(d - 0.25, time))
    clearTimeout(this.previewTimer)
    this.switchPosition.seek(target)
    this.landing.begin(target, this.currentTime(), performance.now())
    this.seekOpening(target)
  }

  /** An engine-requested jump must not overwrite a pending user destination. */
  seekOpening = (target: number) => {
    if (this.engine) this.engine.seek(target)
    else if (this.video) this.video.currentTime = target
  }
  seekBy = (delta: number) => this.seekTo(this.currentTime() + delta)

  /** The Back and Forward buttons, double-tap and arrow keys: Skip Back or Skip Forward seconds from Settings, with the flash
   *  that says so. `side` is where a double-tap landed. */
  skip(direction: -1 | 1, side?: Feedback['side']) {
    const { seekBack, seekForward } = playbackPreferences(settingsStore.get())
    const seconds = direction < 0 ? seekBack : seekForward
    this.seekBy(direction * seconds)
    this.flash(direction < 0 ? 'back10' : 'forward10', side ? `${seconds} seconds` : undefined, side, seconds)
  }

  /** Shows the seek preview at `time` for a moment, for seeks that aren't made on the scrubber (the arrow keys). */
  peek(time: number) {
    this.peekListeners.forEach((l) => l(time))
  }
  onPeek(listener: (time: number) => void) {
    this.peekListeners.add(listener)
    return () => void this.peekListeners.delete(listener)
  }

  /** The picture follows a dragged scrubber, at most four times a second so a stream isn't asked
   *  for a segment per pixel. The remuxer seeks through the file's index, so it waits for the release. */
  previewSeek(time: number) {
    const video = this.video
    if (!video || this.engine?.kind === 'remux' || this.engine?.kind === 'universal') return
    const run = () => {
      this.previewAt = performance.now()
      const v = video as HTMLVideoElement & { fastSeek?: (t: number) => void }
      if (v.fastSeek) v.fastSeek(time)
      else video.currentTime = time
    }
    clearTimeout(this.previewTimer)
    const wait = 250 - (performance.now() - this.previewAt)
    if (wait <= 0) run()
    else this.previewTimer = window.setTimeout(run, wait)
  }

  /** One frame at a time while paused (`,` and `.`). Browsers don't expose the frame rate, so a
   *  thirtieth of a second stands in: close enough to step through a shot. */
  step(frames: number) {
    const video = this.video
    if (!video || !video.paused) return
    this.seekTo(video.currentTime + frames / 30)
  }

  setVolume(volume: number) {
    const video = this.video
    if (!video) return
    const v = Math.min(1, Math.max(0, volume))
    if (volumeSettable) video.volume = v
    video.muted = v === 0
    // A volume chosen while the sleep timer fades the sound is what it fades from.
    if (this.fade) this.fade.base = v
    prefs.set({ volume: v || prefs.get().volume, muted: video.muted })
  }
  toggleMute = () => {
    const video = this.video
    if (!video) return
    video.muted = !video.muted
    if (!video.muted && video.volume === 0) video.volume = 0.5
    prefs.set({ muted: video.muted })
  }
  setRate(rate: number) {
    if (!this.video) return
    this.video.playbackRate = rate
    this.video.defaultPlaybackRate = rate
  }
  setFit = (fit: PlayerState['fit']) => this.set({ fit })

  // MARK: Hold for double speed

  /** Plays at 2× while held (a finger on the picture, or the X key), then goes back to the speed it was at. Does
   *  nothing while paused, as in the apps. Returns whether it started. */
  holdFast(on: boolean): boolean {
    const video = this.video
    if (!video) return false
    if (on) {
      if (this.held !== null || video.paused) return false
      this.held = video.playbackRate
      video.playbackRate = 2
      this.set({ fast: true })
      return true
    }
    if (this.held === null) return false
    video.playbackRate = this.held
    this.held = null
    this.set({ fast: false })
    return true
  }

  // MARK: Sleep timer

  /** After this long, or at the end of this episode or film. The sound fades over the last 30 seconds, then the
   *  picture pauses. Where the browser won't let a page set the volume (iPhone and iPad) it just pauses. */
  setSleep(choice: SleepChoice | null) {
    this.restoreFade()
    sleepTimer.set(choice)
    this.notify(choice === null ? 'Sleep timer off.' : sleepSetNotice(choice))
  }
  private restoreFade() {
    if (this.fade && this.video && volumeSettable) this.video.volume = this.fade.base
    this.fade = null
  }
  private tickSleep() {
    const video = this.video
    const check = sleepTimer.check()
    if (!video || !check) return
    if (check.fire) {
      this.restoreFade()
      sleepTimer.clear()
      if (!video.paused) {
        video.pause()
        this.notify(sleepDoneNotice)
      }
      return
    }
    if (check.level < 1 && volumeSettable && !video.paused) {
      this.fade ??= { base: video.volume }
      video.volume = this.fade.base * check.level
    }
  }
  /** The sleep timer says this episode is the last (End of Episode or Movie): the next one isn't to start by itself. */
  get sleepHold(): boolean {
    return this.endedBySleep || sleepTimer.choice === 'end'
  }
  /** Called when the video ends with the sleep timer waiting for that: the screen closes the player. */
  onSleepEnd(listener: () => void) {
    this.sleepEndListeners.add(listener)
    return () => void this.sleepEndListeners.delete(listener)
  }

  /** Ten seconds back, with subtitles showing just for that stretch even if they are off, then as they were. */
  replayWithSubtitles() {
    const video = this.video
    if (!video) return
    const until = video.currentTime
    this.seekTo(until - replaySeconds)
    this.flash('back10')
    this.poke()
    const { subtitles, subtitleId } = this.state
    // Asked again while the first replay's subtitles are still up: it is the same replay, from the new moment.
    if (this.replay && subtitleId === this.replay.id) {
      this.replay.until = until
      this.replay.startedAt = performance.now()
      return
    }
    const { subtitleLanguages } = settingsStore.get()
    const plan = planReplay(subtitles, subtitleId, subtitleLanguages.length ? subtitleLanguages : [navigator.language])
    if (plan.kind === 'seek') return
    if (plan.kind === 'none') {
      this.notify('This video has no subtitles to show.')
      return
    }
    const id = plan.track.id
    const last = this.lastSubtitle
    this.endReplay()
    const replay = { id, until, startedAt: performance.now(), last, timer: 0 }
    this.replay = replay
    void this.selectSubtitle(id, false).then(() => {
      // Choosing them for a moment isn't choosing them: C still brings back what was picked before.
      this.lastSubtitle = last
    })
    replay.timer = window.setInterval(() => {
      if (!replayDone({ startedAt: replay.startedAt, now: performance.now(), time: video.currentTime, until: replay.until })) return
      // The viewer picking something themselves in the meantime stands.
      if (this.state.subtitleId === id) void this.selectSubtitle(null, false)
      this.endReplay()
    }, 250)
  }
  private endReplay() {
    if (!this.replay) return
    clearInterval(this.replay.timer)
    this.replay = null
  }

  // MARK: Subtitle delay

  /** Shifts the subtitles Marquee draws; positive shows them later. Remembered for the title until the page closes. */
  setSubtitleDelay(seconds: number) {
    const delay = clampDelay(seconds)
    rememberDelay(this.context.key, delay)
    this.set({ subtitleDelay: delay })
    this.ass?.setDelay(delay)
  }

  // MARK: Subtitle auto-sync

  /** Listens to the soundtrack for about a minute as it plays and moves the subtitles to fit the dialogue, as the apps'
   *  Auto-sync does. The result is an absolute delay (the cues are compared as the file wrote them), so it replaces the
   *  current one, Settings' Sync Offset included; the viewer can still nudge it. Needs Web Audio to be allowed to hear
   *  the stream, which is the same condition as Volume Boost. */
  async syncSubtitles() {
    const video = this.video
    if (!video || this.syncing) return
    const say = (note: string) => {
      this.set({ sync: { listening: false, left: 0, note } })
      // The panel is the place to read it; with the panel closed, a notice says it.
      if (!this.state.panel) this.notify(note)
    }
    const id = this.state.subtitleId
    const cues = this.subtitleCues()
    if (id === null) return say(syncProblems.noSubtitles)
    if (this.state.picture) return say(syncProblems.picture)
    if (!cues) return say(syncProblems.noSubtitles)
    if (!this.state.boostable) return say(syncProblems.deaf)
    if (video.muted) return say(syncProblems.muted)
    if (video.paused) return say(syncProblems.paused)

    const abort = (this.syncing = new AbortController())
    this.set({ sync: { listening: true, left: 60, note: '' } })
    try {
      // Called from the viewer's own click, which Web Audio needs before it will run.
      const tap = await this.boost?.tap()
      if (!tap) return say(syncProblems.deaf)
      const spans = Array.from({ length: cues.length }, (_, i) => ({ start: cues[i]!.startTime, end: cues[i]!.endTime }))
      const { listen } = await import('./subtitleListen')
      const heard = await listen({ tap, video, cues: spans, signal: abort.signal, progress: (left) => this.set({ sync: { listening: true, left, note: '' } }) })
      if (heard.kind === 'cancelled') return this.set({ sync: idleSync })
      if (this.state.subtitleId !== id) return say(syncProblems.changed)
      if (heard.kind === 'deaf') return say(syncProblems.deaf)
      if (heard.kind === 'none') return say(syncProblems.none)
      const delay = clampDelay(heard.offset)
      const change = delay - this.state.subtitleDelay
      this.setSubtitleDelay(delay)
      say(syncMoved(change))
    } finally {
      if (this.syncing === abort) this.syncing = null
    }
  }

  cancelSync() {
    this.syncing?.abort()
    this.syncing = null
    if (this.state.sync.listening) this.set({ sync: idleSync })
  }

  // MARK: Volume Boost

  /** Applies Settings' boost to this stream, once it can: where the stream allows it, and (the first time) from
   *  a tap or key press, which `gesture` says. A boost that can't start says so and goes back to Off. */
  async applyBoost(gesture: boolean) {
    const boost = this.boost
    const db = settingsStore.get().volumeBoostDB ?? 0
    if (!boost || !this.state.boostable || (db === 0 && !boost.active)) return
    if (!gesture && !boost.active && navigator.userActivation?.hasBeenActive === false) return
    await boost.set(db)
    if (gesture && db > 0 && !boost.active) {
      settingsStore.set({ volumeBoostDB: 0 })
      this.notify('Volume Boost couldn’t start in this browser.')
    }
  }
  setVolumeBoost(db: number) {
    settingsStore.set({ volumeBoostDB: clampBoost(db) })
    void this.applyBoost(true)
  }

  // MARK: Open in another app

  /** What "Open in" can offer for the stream on screen: the apps on this platform and the address they would get. */
  externalLink(): { platform: NonNullable<ReturnType<typeof detectPlatform>>; address: string } | undefined {
    const platform = detectPlatform(navigator.userAgent, navigator.maxTouchPoints)
    const address = this.source && streamLink(this.source, platform)
    return platform && address ? { platform, address } : undefined
  }
  /** Pauses (which saves the place) and hands the stream to another app, with the resume point where it takes one. */
  openExternally(id: ExternalPlayerId) {
    const link = this.externalLink()
    const video = this.video
    if (!link || !video) return
    const position = video.currentTime > 30 ? video.currentTime : undefined
    const url = launchURL(id, link.address, { position, filename: this.source?.filename })
    if (!url) return
    video.pause()
    this.notify(`Opening ${externalPlayerTitle(id)}. If nothing happens, it isn’t installed on this device.`)
    window.location.href = url
  }

  // MARK: Skipping

  setSegments = (segments: SkipSegment[]) => this.set({ segments })
  setChapters = (chapters: Chapter[]) => this.set({ chapters })
  setUpNextShown = (upNext: boolean) => this.set({ upNext })

  /** What S and Enter do right now, by who offers it (the Skip button, the Up Next card). */
  private skipActions = new Map<string, () => void>()
  registerSkip(owner: string, action: (() => void) | null) {
    if (action) this.skipActions.set(owner, action)
    else this.skipActions.delete(owner)
  }
  /** Does the skip on offer, if there is one. */
  skipNow(): boolean {
    const action = this.skipActions.values().next().value
    if (!action) return false
    action()
    return true
  }
  // Playback Info shares the picture corner cleanly without dismissing active option panels.
  toggleInfo = () => this.set({ info: !this.state.info })

  // MARK: Tracks

  async selectAudio(id: string, remember = true) {
    await this.engine?.selectAudio(id)
    const track = this.state.audio.find((t) => t.id === id)
    this.set({ audioId: id })
    if (remember) {
      this.manual.audio = true
      const language = track && trackLanguage(track)
      this.viewingChoice.audio = language
      if (this.remembers() && language) titleChoices.set(this.context.key!, { audio: language })
    }
    // Subtitles follow what's heard (Foreign Audio Only), unless they were chosen by hand too.
    this.applyPreferences()
  }

  async selectSubtitle(id: string | null, remember = true) {
    const token = ++this.subtitleToken
    this.stopAss()
    const previous = this.state.subtitleTrack
    if (previous && ownTracks.has(previous)) previous.mode = 'disabled'
    const info = id ? this.state.subtitles.find((t) => t.id === id) : undefined
    this.set({ subtitleId: id, subtitleTrack: null, picture: null })
    if (remember) {
      this.manual.subtitles = true
      const subtitle = id ? info && trackLanguage(info) : null
      this.viewingChoice.subtitle = subtitle
      if (this.remembers()) titleChoices.set(this.context.key!, { subtitle })
    }
    if (!id) {
      await this.engine?.selectSubtitle(null)
      return
    }
    this.lastSubtitle = id
    let track: TextTrack | null = null
    try {
      if (id.startsWith('ext:')) {
        await this.engine?.selectSubtitle(null)
        track = await this.loadExternal(id)
      } else if (id.startsWith('dl:')) {
        await this.engine?.selectSubtitle(null)
        track = this.online.get(id)?.track ?? null
      } else {
        track = (await this.engine?.selectSubtitle(id.slice(3))) ?? null
      }
    } catch {
      if (token === this.subtitleToken) {
        this.set({ subtitleId: null })
        this.flash('subtitles', 'Couldn’t load those subtitles')
      }
      return
    }
    if (token !== this.subtitleToken) return
    if (track) track.mode = this.state.systemDraws ? 'showing' : 'hidden'
    this.set({ subtitleTrack: track, picture: this.engine?.pictures?.() ?? null })
    void this.showStyled(id, token)
  }

  /** C: subtitles off, or back on with the last ones chosen (else ones in the viewer's languages). */
  toggleSubtitles() {
    const { subtitleId, subtitles } = this.state
    if (subtitleId) {
      void this.selectSubtitle(null)
      this.flash('subtitles', 'Subtitles Off')
      return
    }
    const { subtitleLanguages } = settingsStore.get()
    const mine = pickSubtitle(subtitles, { preferences: { subtitleLanguages: subtitleLanguages.length ? subtitleLanguages : [navigator.language], subtitleMode: 'always' } })
    const pick = subtitles.find((t) => t.id === this.lastSubtitle) ?? mine ?? subtitles.find((t) => !t.unavailable)
    if (!pick) {
      this.flash('subtitles', 'No Subtitles')
      return
    }
    void this.selectSubtitle(pick.id)
    this.flash('subtitles', pick.label)
  }

  // MARK: Online subtitles

  /** Keep Original ASS Styling: an ASS track is drawn by libass (ass.ts, loaded now and not before) instead of by the
   *  overlay, so its colours, sizes and placement are the author's. The overlay shows the plain lines until libass is
   *  ready, then steps aside; if libass can't run, they stay. */
  private async showStyled(id: string, token: number) {
    const script = this.scripts.get(id)
    const video = this.video
    if (!script || !video || !normaliseSubtitleOptions(settingsStore.get().subtitleOptions).keepASSStyling) return
    try {
      const { startAss } = await import('./ass')
      const handle = await startAss(video, script, this.state.subtitleDelay)
      if (token !== this.subtitleToken) {
        handle.destroy()
        return
      }
      this.ass = handle
      this.set({ subtitleTrack: null })
    } catch {
      if (token === this.subtitleToken) this.flash('subtitles', 'Couldn’t draw the original styling')
    }
  }

  private stopAss() {
    this.ass?.destroy()
    this.ass = null
  }

  /** What a search for this title would ask, or why it can't be made: the title isn't known yet, or no service has a key. */
  subtitleSearchPlan(languages?: string[]): SubtitleSearchPlan {
    const title = this.title
    if (!title) return { problem: 'title' }
    const settings = settingsStore.get()
    const options = normaliseSubtitleOptions(settings.subtitleOptions)
    const credentials = credentialsOf(settings)
    const enabled = usableProviders(credentials, options.providers)
    if (enabled.length === 0) return { problem: 'services' }
    const mine = languages ?? settings.subtitleLanguages
    return {
      query: { type: title.type, tmdbId: title.tmdbId, imdbId: title.imdbId, season: title.season, episode: title.episode, languages: mine.length ? mine : [navigator.language.slice(0, 2).toLowerCase()] },
      credentials,
      enabled,
      preferSDH: options.type === 'sdh',
    }
  }

  /** Asks every service that has a key. The last answer is kept, so reopening the page is instant. */
  async searchSubtitles(plan: Extract<SubtitleSearchPlan, { query: SubtitleQuery }>, signal?: AbortSignal, onProgress?: (outcome: ProviderOutcome) => void): Promise<SearchOutcome> {
    const key = JSON.stringify([plan.query, plan.enabled, plan.preferSDH, plan.credentials])
    if (this.lastSearch?.key === key) return this.lastSearch.outcome
    const { searchSubtitles } = await import('../../lib/subtitles/search')
    const outcome = searchSubtitles(plan.query, plan.credentials, { enabled: plan.enabled, preferSDH: plan.preferSDH, signal, onProgress })
    this.lastSearch = { key, outcome }
    // A search that was cancelled or failed outright isn't worth keeping.
    outcome.catch(() => {
      if (this.lastSearch?.key === key) this.lastSearch = null
    })
    return outcome
  }

  /** Downloads a result and makes it a track of its own, then shows it. `remember` is false for the automatic search, so
   *  a subtitle the viewer didn't ask for isn't remembered as their choice. */
  async addSubtitle(result: SubtitleResult, remember = true, signal?: AbortSignal): Promise<void> {
    const video = this.video
    if (!video) throw new SubtitleError('The player isn’t ready yet. Try again in a moment.')
    const known = [...this.online.values()].find((o) => o.result.id === result.id)
    if (known) return this.selectSubtitle(known.info.id, remember)
    const { downloadSubtitle } = await import('../../lib/subtitles/download')
    const title = this.title
    const episode = title?.season !== undefined && title.episode !== undefined ? { season: title.season, episode: title.episode } : undefined
    const got = await downloadSubtitle(result, credentialsOf(settingsStore.get()), { plan: planFor, learn, episode, signal })
    const cues = parseSubtitles(got.text, got.format as SubtitleFormat)
    if (cues.length === 0) throw new SubtitleError('That subtitle file has no lines Marquee can read. Choose another.')
    const id = `dl:${++this.onlineCount}`
    const label = result.hearingImpaired ? `${result.languageName} (SDH)` : result.languageName
    const track = video.addTextTrack('subtitles', label, result.language)
    ownTracks.add(track)
    track.mode = 'hidden'
    for (const cue of cues) track.addCue(new VTTCue(cue.start, cue.end, cue.text))
    if (got.format === 'ass') this.scripts.set(id, got.text)
    this.online.set(id, { info: { id, label, language: result.language, online: true, hearingImpaired: result.hearingImpaired, note: `Downloaded from ${providerNames[result.provider]}` }, result, track })
    // Picked by hand, so the list rebuilding below mustn't give the choice back to Settings.
    if (remember) this.manual.subtitles = true
    this.refreshTracks()
    await this.selectSubtitle(id, remember)
  }

  /** The id of the track a downloaded result became, when it has become one. */
  trackForResult = (resultId: string): string | undefined => [...this.online.values()].find((o) => o.result.id === resultId)?.info.id

  /** Waits for the stream's tracks to settle, then fetches what Settings ask for and the file lacks. */
  private scheduleAutoSearch(languages: string[]) {
    const key = languages.join(',')
    if (this.autoSearch.key === key) return
    clearTimeout(this.autoSearch.timer)
    this.autoSearch = { key, ran: false, timer: window.setTimeout(() => void this.runAutoSearch(languages), 2500) }
  }

  private cancelAutoSearch() {
    clearTimeout(this.autoSearch.timer)
    if (!this.autoSearch.ran) this.autoSearch.key = ''
  }

  private async runAutoSearch(languages: string[]) {
    this.autoSearch.ran = true
    const plan = this.subtitleSearchPlan(languages)
    if ('problem' in plan) return
    const token = this.subtitleToken
    try {
      const { results } = await this.searchSubtitles(plan)
      const { languageKey } = await import('../../lib/subtitles/names')
      const wanted = new Set(languages.map(languageKey))
      const best = results.find((r) => wanted.has(languageKey(r.language)))
      // The viewer may have chosen something while this ran; and a forced-only track shown meanwhile may be replaced.
      const showing = this.state.subtitles.find((t) => t.id === this.state.subtitleId)
      if (!best || this.manual.subtitles || token !== this.subtitleToken || (showing && !isForced(showing))) return
      await this.addSubtitle(best, false)
    } catch {
      // Unasked for, so unreported: the search page says what went wrong when the viewer opens it.
    }
  }

  /** An external SRT, WebVTT or ASS file, read into cues on a hidden text track of our own. */
  private async loadExternal(id: string): Promise<TextTrack | null> {
    const cached = this.external.get(id)
    if (cached) return cached
    const sub = this.source?.subtitles?.[Number(id.slice(4))]
    const video = this.video
    if (!sub || !video) return null
    const response = await fetch(sub.url)
    if (!response.ok) throw new Error(`Subtitles answered ${response.status}`)
    const text = await response.text()
    if (sub.format === 'ass') this.scripts.set(id, text)
    const cues = parseSubtitles(text, sub.format)
    const track = video.addTextTrack('subtitles', sub.label, sub.language ?? '')
    ownTracks.add(track)
    track.mode = 'hidden'
    for (const cue of cues) track.addCue(new VTTCue(cue.start, cue.end, cue.text))
    this.external.set(id, track)
    return track
  }

  // MARK: Controls

  showControls(autoHide = true) {
    clearTimeout(this.hideTimer)
    this.set({ controls: true })
    this.root?.removeAttribute('data-idle')
    if (autoHide) this.scheduleHide()
  }
  /** Pointer movement: show, and start the hide timer again. Cheap when they're already showing. */
  poke = () => this.showControls()
  /** Whether the controls are on screen (and so can take focus: hidden ones are inert). */
  get controlsShowing() {
    return this.state.controls
  }
  scheduleHide() {
    clearTimeout(this.hideTimer)
    this.hideTimer = window.setTimeout(() => {
      if (this.video?.paused || this.scrubbing || this.hovering || this.state.panel) return
      // Someone tabbing through the controls is using them: they stay until focus leaves.
      const focus = document.activeElement
      if (focus && focus !== this.video && this.root?.contains(focus) && focus.matches(':focus-visible')) return this.scheduleHide()
      this.hideControls()
    }, hideAfter)
  }
  hideControls() {
    if (this.state.panel || this.video?.paused) return
    clearTimeout(this.hideTimer)
    this.set({ controls: false })
    // The cursor goes with the controls. Written to the element so the screen doesn't re-render.
    this.root?.setAttribute('data-idle', '')
  }
  toggleControls = () => (this.state.controls ? this.hideControls() : this.showControls())

  /** The attribute is for the stylesheet, which moves the subtitles clear of the panel; it's written to the
   *  element, like the idle cursor, so the screen doesn't re-render. */
  setStyling = (styling: PlayerState['styling']) => {
    if (this.state.styling === styling) return
    this.set({ styling })
    this.root?.toggleAttribute('data-styling', styling !== null)
  }

  /** Because You Watched stands over the picture's corner while the credits roll: its size goes to the stylesheet, which
   *  moves the subtitles clear of it (beside it on a wide window, above it on a narrow one). Written to the element, as
   *  the styling attribute is, so the screen doesn't re-render. `null` when the card goes. */
  setCardClear = (size: { width: number; height: number } | null) => {
    const root = this.root
    if (!root) return
    root.toggleAttribute('data-card', size !== null)
    if (size) {
      root.style.setProperty('--card-w', `${Math.ceil(size.width)}px`)
      root.style.setProperty('--card-h', `${Math.ceil(size.height)}px`)
    } else {
      root.style.removeProperty('--card-w')
      root.style.removeProperty('--card-h')
    }
  }

  setPanel = (panel: Panel) => {
    this.set({ panel })
    // Options and Tracks stand on the right of a wide window: the stylesheet keeps the subtitles beside them.
    this.root?.toggleAttribute('data-options', panel === 'options' || panel === 'tracks')
    if (panel) this.showControls(false)
    else this.scheduleHide()
  }

  /** Options, Audio and Subtitles, the episodes shelf and Playback Info: their size goes to the
   *  stylesheet, which keeps the text subtitles clear (beside the panel on a wide window, above it on a phone held
   *  upright), and to the picture subtitles, which ask `clearances`. `null` when the panel goes. */
  setSheetClear = (kind: 'panel' | 'shelf' | 'info', size: { width: number; room: number } | null) => {
    this.noteClearance(kind, size)
    const root = this.root
    if (!root) return
    root.toggleAttribute(`data-clear-${kind}`, size !== null)
    if (size) {
      root.style.setProperty(`--clear-${kind}-w`, `${Math.ceil(size.width)}px`)
      root.style.setProperty(`--clear-${kind}-room`, `${Math.ceil(size.room)}px`)
    } else {
      root.style.removeProperty(`--clear-${kind}-w`)
      root.style.removeProperty(`--clear-${kind}-room`)
    }
  }

  /** The panels that are over the picture, and when they change. Not state: the screen doesn't re-render for it. */
  clearances = new Map<ClearKind, Clearance>()
  private clearanceListeners = new Set<() => void>()
  onClearance(listener: () => void) {
    this.clearanceListeners.add(listener)
    return () => void this.clearanceListeners.delete(listener)
  }
  private noteClearance(kind: ClearKind, size: { width: number; room: number } | null) {
    if (size) this.clearances.set(kind, { kind, width: Math.ceil(size.width), room: Math.ceil(size.room) })
    else if (!this.clearances.delete(kind)) return
    this.clearanceListeners.forEach((l) => l())
  }

  /** The track behind the subtitles being shown, also while libass draws them. */
  private textTrack(): TextTrack | undefined {
    const id = this.state.subtitleId
    return this.state.subtitleTrack ?? (id ? (this.online.get(id)?.track ?? this.external.get(id)) : undefined)
  }

  /** Gives the subtitles to the system, or takes them back, with the picture. Only Safari draws them in its small window, and says
   *  which way it shows the video; elsewhere the page keeps them. A subtitle delay stays behind: the system reads the file's times. */
  private handOverSubtitles(fullscreen = false) {
    const mode = (this.video as WebKitVideo | null)?.webkitPresentationMode
    const on = fullscreen || (mode !== undefined && mode !== 'inline')
    if (on === this.state.systemDraws) return
    const track = this.textTrack()
    if (track) track.mode = on ? 'showing' : 'hidden'
    this.set({ systemDraws: on })
  }

  /** The lines of the subtitles being shown, whichever way they're drawn (libass has none on the overlay's track). Null for picture subtitles and when there are none. */
  subtitleCues(): ArrayLike<{ startTime: number; endTime: number; text: string }> | null {
    const track = this.textTrack()
    return track?.cues && track.cues.length > 0 ? (track.cues as unknown as ArrayLike<VTTCue>) : null
  }

  // MARK: Feedback

  /** A short sentence over the picture, as the apps' notices are: a few seconds, then gone. */
  onNotice(listener: (text: string) => void) {
    this.noticeListeners.add(listener)
    return () => void this.noticeListeners.delete(listener)
  }
  notify(text: string) {
    this.noticeListeners.forEach((l) => l(text))
  }

  onFeedback(listener: (f: Feedback) => void) {
    this.feedbackListeners.add(listener)
    return () => void this.feedbackListeners.delete(listener)
  }
  flash(icon: FeedbackIcon, text?: string, side?: Feedback['side'], seconds?: number) {
    const f = { id: ++this.feedbackId, icon, text, side, seconds }
    this.feedbackListeners.forEach((l) => l(f))
  }

  // MARK: Screens

  toggleFullscreen = () => {
    const d = document as WebKitDocument
    if (d.fullscreenElement ?? d.webkitFullscreenElement) {
      if (d.exitFullscreen) void d.exitFullscreen().catch(() => {})
      else d.webkitExitFullscreen?.()
      return
    }
    const root = this.root as WebKitElement | null
    const video = this.video as WebKitVideo | null
    if (root?.requestFullscreen && document.fullscreenEnabled) void root.requestFullscreen({ navigationUI: 'hide' }).catch(() => {})
    else if (root?.webkitRequestFullscreen) root.webkitRequestFullscreen()
    // iPhone lets only the video itself go full screen, with Apple's own controls.
    else video?.webkitEnterFullscreen?.()
  }

  get canPip() {
    const v = this.video as WebKitVideo | null
    return !!v && settingsStore.get().pictureInPicture !== false && ((document.pictureInPictureEnabled && !v.disablePictureInPicture) || !!v.webkitSupportsPresentationMode?.('picture-in-picture'))
  }
  togglePip = () => {
    const v = this.video as WebKitVideo | null
    if (!v) return
    if (document.pictureInPictureEnabled) {
      if (document.pictureInPictureElement) void document.exitPictureInPicture().catch(() => {})
      else void v.requestPictureInPicture().catch(() => {})
    } else if (v.webkitSetPresentationMode) {
      v.webkitSetPresentationMode(v.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture')
    }
  }
  showCastPicker = () => {
    const v = this.video as WebKitVideo | null
    if (!v) return
    if (this.state.cast === 'airplay') v.webkitShowPlaybackTargetPicker?.()
    else void v.remote?.prompt().catch(() => {})
  }
}

export function usePlayer<S>(controller: PlayerController, select: (state: PlayerState) => S): S {
  return useSyncExternalStore(
    controller.subscribe,
    () => select(controller.get()),
    () => select(controller.get()),
  )
}
