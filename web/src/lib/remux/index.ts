/* Matroska in the browser: a Rust/WebAssembly demuxer and fragmented-MP4 muxer in a Web Worker,
   fed by HTTP range requests and played through Media Source Extensions. The player codes against
   this file; the rest of this folder is the machinery.

   const session = await attachMatroska(videoElement, url, { headers, startAt: 120, signal })
   videoElement.play()
   session.audioTracks / session.subtitleTracks   what the file offers (`converted` tracks are decoded in a worker and re-encoded as Opus;
                                                  DTS and TrueHD say playable: false where that isn't possible)
   await session.selectAudio(id)                  rebuilds the audio from the playhead, picture untouched
   const stop = session.onSubtitleCues(id, cues => …)   text cues arrive as the file is read (SRT, ASS, WebVTT)
   session.selectPictures(id)                      picture subtitles (PGS, VobSub): decoded in the worker; session.pictureAt(t) is what's on screen
   session.chapters / session.onChapters(list => …) the file's chapters, wherever it keeps them (the far end of a big file is read after the start)
   await session.seek(seconds)                    or just set video.currentTime: both are handled
   session.netStats / session.onStats(stats => …)  how fast the file is arriving (bytes per second), its average bitrate, requests in flight
   session.onError(message => …)                  mid-playback failures (the initial ones reject attachMatroska)
   session.onAudioFailed(() => …)                 converting the audio failed: the picture plays on without sound
   const thumb = await session.thumbnail(seconds)  the picture at (the keyframe before) a time, for a seek preview; null when
                                                  superseded or unavailable (session.thumbnailsSupported is false when it never will be)
   session.destroy()

   attachMatroska resolves once the first picture is buffered. It rejects with an Error whose message
   is fit to show (UnplayableError when this browser can't decode the picture or any of the sound,
   NotMatroskaError when the file is some other kind, which the browser's own player may take).
   Nothing from this folder loads until an MKV is played: the worker and its WebAssembly module are
   fetched by the first attachMatroska call. */

import type { FromWorker, HeaderInfo, ToWorker } from './protocol'
import { type BufferKind, isMediaSourceSupported, MseSink, stepTarget, StillClock, typeSupported } from './mse'
import { canConvertAudio } from '../audio/support'
import { silence, type SoundFormat, soundFormat } from '../media/silence'
import { convertedSoundFormat } from '../media/support'
import { type PictureCue, PictureTrack, parsePictureCues } from './pictures'
import { codecName, parseHeader, type Plan, plan as makePlan, supportedMime, UnplayableError } from './tracks'

export { UnplayableError }

export interface RemuxAudioTrack {
  id: number
  label: string
  language?: string
  codec: string
  /** The format as a viewer says it ("Dolby TrueHD", "Dolby Digital Plus"), where `codec` is the MIME codec string. */
  format?: string
  channels?: number
  /** False when this browser can't decode it (DTS, TrueHD) and can't convert it either. */
  playable: boolean
  /** Plays after being decoded in WebAssembly and re-encoded as Opus: stereo, or 5.1 when the session was opened with `surroundAudio`. */
  converted: boolean
  default: boolean
}

export interface RemuxSubtitleTrack {
  id: number
  label: string
  language?: string
  /** Text tracks (SRT, ASS, WebVTT) arrive as cues, image tracks (PGS, VobSub) as bitmaps (`selectPictures`); the rest
   *  (DVB subtitles) can't be shown. */
  kind: 'text' | 'image' | 'unsupported'
  default: boolean
  forced: boolean
}

export interface RemuxChapter {
  title: string
  /** Seconds. */
  start: number
}

export type { PictureCue }

export interface SubtitleCue {
  start: number
  end: number
  text: string
}

export interface RemuxVideoInfo {
  width: number
  height: number
  codec: string
  frameRate?: number
  /** "SDR", "HDR10", "HLG" or "Dolby Vision", as the file declares it. */
  range?: string
  /** The shape the file asks to be shown in, when it differs from the coded size (anamorphic DVD video, say). */
  displayWidth?: number
  displayHeight?: number
  /** The browser can't decode this picture, so the engine decodes it and encodes it again as H.264 while it plays. `codec` is then the file's own (FFmpeg's name). */
  converted?: boolean
}

/** How a converted picture is doing, about once a second. */
export interface ConversionStats {
  /** Seconds of film converted per second of work: 2 means twice as fast as it plays. Null until a couple of seconds have been measured. */
  speed: number | null
  /** The device can't keep up even after skipping frames. */
  slow: boolean
  /** Frames skipped to keep up: 0 none, 1 those nothing refers to, 2 and the loop filter too. */
  skipping: 0 | 1 | 2
}

/** How the network is doing, about once a second while the file is being read. */
export interface NetStats {
  /** Download rate over the last few seconds, counted over the time requests were open (0 before anything arrived). */
  bytesPerSecond: number
  /** The file's average rate, from its length and duration; 0 when either is unknown. A file that arrives slower than this stalls. */
  bitrate: number
  /** Range requests open right now. */
  inFlight: number
}

/** A seek preview: the keyframe at or before the time asked for, drawn at most 320 px wide. The bitmap is the caller's to draw and close. */
export interface RemuxThumbnail {
  bitmap: ImageBitmap
  /** The keyframe's time, which can be a little before the time asked for. */
  time: number
}

export interface RemuxSession {
  duration: number
  audioTracks: RemuxAudioTrack[]
  subtitleTracks: RemuxSubtitleTrack[]
  /** The file's chapters in media time, once read: with the header when the list sits at the start, a moment later when
   *  the SeekHead sends the reader to the far end (`onChapters` says when). Empty until then, and for a file with none. */
  readonly chapters: RemuxChapter[]
  /** Called when the chapters arrive (at once, when they already have). */
  onChapters(listener: (chapters: RemuxChapter[]) => void): () => void
  /** True when the file's header, index and chapters came from an earlier visit (headerCache.ts) and weren't read again. */
  readonly headerCached: boolean
  /** Chooses the picture subtitle track to decode and draw (null: none). Everything already read is decoded at once. */
  selectPictures(trackId: number | null): void
  /** The picture subtitle on screen at `time` (media seconds) for the chosen track, or null. */
  pictureAt(time: number): PictureCue | null
  /** The picture, when the file has one. */
  video?: RemuxVideoInfo
  /** The audio track playing now. */
  readonly audioId: number | null
  /** Switches the audio track, keeping the picture where it is. */
  selectAudio(id: number): Promise<void>
  /** Cues for a text subtitle track, delivered as the file is read (and on seek). */
  onSubtitleCues(trackId: number, listener: (cues: SubtitleCue[]) => void): () => void
  /** Jumps to a time: the worker finds the nearest earlier keyframe through the file's index. */
  seek(seconds: number): Promise<void>
  /** The latest network figures; null until the first second of reading has passed. */
  readonly netStats: NetStats | null
  /** How converting the picture is going; null when the picture isn't converted (or before the first second). */
  readonly conversion: ConversionStats | null
  /** A picture for the scrubber at `seconds`, read from the file on a lane of its own (one at a time, low
   *  priority, after the stream's needs). Resolves with null when a newer request replaced this one, when
   *  the stream needs the connection, or when it can't be made; `thumbnailsSupported` tells those from
   *  "never". Needs WebCodecs and a codec this browser decodes, so H.264 and HEVC depend on the device. */
  thumbnail(seconds: number): Promise<RemuxThumbnail | null>
  /** True once a preview has been made, false once one has been found impossible here, null until either. */
  readonly thumbnailsSupported: boolean | null
  /** Called with each update of `netStats`. */
  onStats(listener: (stats: NetStats) => void): () => void
  /** Failures after playback began (the connection dropped for good, the browser refused data). */
  onError(listener: (message: string) => void): () => void
  /** The converted audio gave out (the decoder or encoder failed). The picture carries on with no sound
   *  and `audioId` is null; choosing a track that plays as it is brings the sound back. Called at once
   *  when that has already happened. */
  onAudioFailed(listener: () => void): () => void
  destroy(): void
}

export interface RemuxOptions {
  /** Which worker reads the file: the Matroska remuxer (the default) or the universal FFmpeg engine (lib/media), which takes any container. */
  engine?: 'matroska' | 'universal'
  headers?: Record<string, string>
  /** The address is the stream proxy's. A failure then says what the proxy answered (the host that
   *  refused it, and why) or that it didn't answer, and is never `BlockedError`. */
  viaProxy?: boolean
  /** Play Dolby Vision as its HDR10 picture alone (profile 5, which has none, stays Dolby Vision). */
  hdr10Only?: boolean
  /** Convert audio the browser can't decode (DTS, TrueHD) while playing. False lists those tracks as unavailable; the default is on. */
  convertAudio?: boolean
  /** Keep 5.1 in converted audio (7.1 is mixed down to it) instead of mixing to stereo. Only for a browser and output that
   *  can play it (`checkSurroundAudio`); the default is stereo. */
  surroundAudio?: boolean
  startAt?: number
  signal?: AbortSignal
}

/** True when this browser has Media Source Extensions (iPhone Safari before iOS 17.1 doesn't). */
export function remuxSupported(): boolean {
  return isMediaSourceSupported()
}

/** Seconds of the buffer a seek must find to count as already loaded. */
const SEEK_MARGIN = 0.5
/** Near the end of a buffered range that the worker isn't extending, it's pointed there. */
const REFILL_WITHIN = 6
/** Sound with less than this ahead of the playhead is about to run out, */
const SOUND_LOW = 1.5
/** and with this much picture read past its end, no more of it is on the way: files keep the two within a second or two of each other. */
const SOUND_MISSING = 5
/** With the whole file read, any gap longer than this is one. */
const SOUND_SHORT = 0.5
const READY_TIMEOUT_MS = 20000
/** How often a clock that ought to be moving is looked at. */
const BEAT_MS = 500

interface Fragment {
  end: number
  epoch: number
  kind: BufferKind
  data: ArrayBuffer
}

class Session implements RemuxSession {
  private declared = 0
  audioTracks: RemuxAudioTrack[] = []
  subtitleTracks: RemuxSubtitleTrack[] = []
  chapters: RemuxChapter[] = []
  headerCached = false
  video?: RemuxVideoInfo
  audioId: number | null = null

  private worker: Worker
  private sink: MseSink
  private plan!: Plan
  private epoch = 1
  private destroyed = false
  private failure: ((error: Error) => void) | null = null
  private errorListeners = new Set<(message: string) => void>()
  private audioFailedListeners = new Set<() => void>()
  private audioFailed = false
  /** What went wrong after the first picture, for a listener that arrives later than it did. */
  private stopped: string | undefined
  private stats: NetStats | null = null
  private convertStats: ConversionStats | null = null
  private statsListeners = new Set<(stats: NetStats) => void>()
  private thumbs = new Map<number, (thumb: RemuxThumbnail | null) => void>()
  private thumbId = 0
  private thumbsSupported: boolean | null = null
  private waiters: { time: number; margin: number; resolve: () => void; timer: ReturnType<typeof setTimeout> }[] = []

  /** Inits seen for this epoch, until the buffers exist. */
  private inits: [{ codec: string; data: ArrayBuffer } | null, { codec: string; data: ArrayBuffer } | null] = [null, null]
  private ready: [boolean, boolean] = [false, false]
  private held: Fragment[] = []
  private initialised = false
  private opening: Promise<void> = Promise.resolve()
  private videoInit: ArrayBuffer | null = null
  /** The newest fragment of the chosen sound, and its format (see `fillSound`). */
  private lastSound: ArrayBuffer | null = null
  private soundFormat: SoundFormat | null = null
  /** The kind whose range decides whether a time is buffered. */
  private primary: BufferKind = 0
  /** Where this epoch's fragments begin and end (the worker's reading position), once any have arrived. */
  private began: number | null = null
  private front: number | null = null
  private restartAt = 0
  private eof = false
  private headerReceived!: (info: HeaderInfo) => void
  private chapterListeners = new Set<(chapters: RemuxChapter[]) => void>()
  private pictureTracks = new Map<number, PictureTrack>()
  private pictureId: number | null = null
  private firstReady: (() => void) | null = null

  private cues = new Map<number, { list: SubtitleCue[]; seen: Set<string>; listeners: Set<(cues: SubtitleCue[]) => void> }>()
  private cleanups: (() => void)[] = []

  constructor(
    private element: HTMLVideoElement,
    private url: string,
    private options: RemuxOptions,
  ) {
    // The literal forms are what let the bundler find each worker; neither is fetched until its engine is used.
    this.worker = options.engine === 'universal' ? new Worker(new URL('../media/worker.ts', import.meta.url), { type: 'module' }) : new Worker(new URL('./worker.ts', import.meta.url), { type: 'module' })
    this.sink = new MseSink(element, {
      onPressure: (ahead) => this.send({ type: 'pressure', ahead }),
      onStreaming: (streaming) => this.send({ type: 'hold', hold: !streaming }),
      onChange: () => this.changed(),
      onTrimmedSeek: () => this.ensure(this.element.currentTime),
      onError: (message) => this.fail(message),
    })
  }

  /** The file's declared length, or what the browser has worked out so far for the rare file that doesn't declare one. */
  get duration(): number {
    return this.declared || (Number.isFinite(this.element.duration) ? this.element.duration : 0)
  }

  private send(message: ToWorker) {
    if (!this.destroyed) this.worker.postMessage(message)
  }

  private fail(message: string, kind: 'blocked' | 'notMatroska' | null = null, found?: { sniff?: string; sound?: string[] }) {
    if (this.destroyed) return
    if (this.failure) {
      const reject = this.failure
      this.failure = null
      reject(kind === 'blocked' ? new BlockedError(message) : kind === 'notMatroska' ? new NotMatroskaError(message, found?.sniff, found?.sound) : new Error(message))
    } else {
      this.stopped ??= message
      for (const listener of this.errorListeners) listener(message)
    }
  }

  async start(): Promise<Session> {
    const { element: video, options } = this
    // Whichever of these fails first (the worker, the browser, the caller aborting) ends the wait.
    const failed = new Promise<never>((_, reject) => {
      this.failure = reject
    })
    failed.catch(() => {})
    const header = new Promise<HeaderInfo>((resolve) => {
      this.headerReceived = resolve
    })
    const first = new Promise<void>((resolve) => {
      this.firstReady = resolve
    })

    this.worker.onmessage = (event: MessageEvent<FromWorker>) => this.receive(event.data)
    this.worker.onerror = () => this.fail('Marquee couldn’t start its video reader. Reload the page and try again.')
    const onAbort = () => (this.failure ? this.failure(new DOMException('Stopped', 'AbortError')) : this.destroy())
    options.signal?.addEventListener('abort', onAbort, { once: true })
    this.cleanups.push(() => options.signal?.removeEventListener('abort', onAbort))
    if (options.signal?.aborted) throw new DOMException('Stopped', 'AbortError')

    this.send({ type: 'open', url: this.url, headers: options.headers ?? {}, viaProxy: options.viaProxy ?? false, hdr10Only: options.hdr10Only ?? false, surround: options.surroundAudio ?? false, audioOut: convertedAudio()?.out })
    const opened = this.sink.open()
    opened.catch((error: Error) => this.fail(error.message))
    const info = await Promise.race([header, failed])
    await Promise.race([opened, failed])

    // The Matroska remuxer converts through WebCodecs' Opus encoder; the universal engine encodes in its own module, so only the output format must play here.
    const universal = options.engine === 'universal'
    // A picture no decoder here plays: can this browser encode it again? Asked only when it comes to that.
    let convertedVideo: { mime: string } | null = null
    if (universal && !info.tracks.some((t) => t.type === 'video' && t.supported && supportedMime('video', t.codec, typeSupported))) {
      const t = info.tracks.find((x) => x.type === 'video' && x.decode === 'ffmpeg')
      if (t) {
        const { pickEncoder } = await import('../media/transcode')
        const config = await pickEncoder(t.width || 1280, t.height || 720, t.frameRate || 24)
        if (config) convertedVideo = { mime: `video/mp4; codecs="${config.codec}"` }
      }
    }
    this.plan = universal ? makePlan(info, typeSupported, options.convertAudio !== false, convertedAudio()?.mime ?? null, convertedVideo) : makePlan(info, typeSupported, canConvertAudio() && options.convertAudio !== false)
    this.declared = info.duration ?? 0
    this.audioTracks = this.plan.audio.map(({ mime: _mime, ...track }) => track)
    this.subtitleTracks = this.plan.subtitles
    this.audioId = this.plan.defaultAudio
    this.primary = this.plan.video ? 0 : 1
    const track = this.plan.video?.track
    if (track) {
      const converted = this.plan.video?.converted === true
      this.video = { width: track.width ?? 0, height: track.height ?? 0, codec: converted ? codecName(track.codecId) : track.codec, frameRate: track.frameRate, range: track.range, displayWidth: track.displayWidth, displayHeight: track.displayHeight, converted: converted || undefined }
    }
    this.sink.setDuration(this.declared)

    const at = Math.max(0, options.startAt ?? 0)
    this.restartAt = at
    if (at > 0) video.currentTime = at

    for (const [event, handler] of [
      ['timeupdate', () => this.tick()],
      ['seeking', () => this.ensure(video.currentTime)],
      ['waiting', () => (this.stepOverGap(), this.tick())],
    ] as const) {
      video.addEventListener(event, handler)
      this.cleanups.push(() => video.removeEventListener(event, handler))
    }

    const beat = setInterval(() => this.beat(), BEAT_MS)
    this.cleanups.push(() => clearInterval(beat))

    this.send({ type: 'start', epoch: this.epoch, video: track?.id ?? 0, audio: this.audioId ?? 0, at, convert: this.isConverted(this.audioId), convertVideo: this.plan.video?.converted === true })
    await Promise.race([first, failed])
    this.failure = null
    return this
  }

  // MARK: Messages from the worker

  private receive(message: FromWorker) {
    if (this.destroyed) return
    switch (message.type) {
      case 'header':
        this.headerCached = message.cached
        this.headerReceived(parseHeader(message.json))
        return
      case 'chapters':
        this.chapters = message.chapters
        for (const listener of this.chapterListeners) listener(this.chapters)
        return
      case 'pictures': {
        const cues = parsePictureCues(message.bytes)
        let list = this.pictureTracks.get(message.track)
        if (!list) {
          // Only the track in use is kept: a switch starts the new one from what the worker decodes again.
          if (message.track !== this.pictureId) return
          this.pictureTracks.set(message.track, (list = new PictureTrack()))
        }
        list.add(cues)
        return
      }
      case 'error':
        this.fail(message.message, message.blocked ? 'blocked' : message.notMatroska ? 'notMatroska' : null, message)
        return
      case 'cues':
        this.takeCues(message.cues)
        return
      case 'thumb':
        this.thumbsSupported = true
        this.thumbDone(message.id, { bitmap: message.bitmap, time: message.time })
        return
      case 'thumb-none':
        this.thumbDone(message.id, null)
        return
      case 'thumbs-unsupported':
        this.thumbsSupported = false
        return
      case 'stats':
        this.stats = { bytesPerSecond: message.bytesPerSecond, bitrate: message.bitrate, inFlight: message.inFlight }
        this.convertStats = message.convert ?? null
        for (const listener of this.statsListeners) listener(this.stats)
        return
    }
    if (message.epoch !== this.epoch) return
    switch (message.type) {
      case 'audio-failed':
        void this.dropAudio()
        return
      case 'init':
        // Sound that was given up on may still have a message or two on the way.
        if (message.kind === 1 && this.audioId === null) return
        this.inits[message.kind] = { codec: message.codec, data: message.data }
        this.openBuffers()
        return
      case 'fragment': {
        if (message.kind === 1 && this.audioId === null) return
        if (message.kind === 0 && message.key) this.sink.noteKeyframe(message.start)
        if (message.kind === this.primary) {
          if (this.began === null) this.startWhereDataBegins(message.start)
          this.began ??= message.start
          this.front = Math.max(this.front ?? 0, message.end)
        }
        if (message.kind === 1) this.lastSound = message.data
        const fragment = { epoch: message.epoch, kind: message.kind, data: message.data, end: message.end }
        if (this.ready[message.kind]) this.sink.append(message.kind, message.epoch, message.data, () => this.epoch, message.end)
        else this.held.push(fragment)
        return
      }
      case 'done':
        this.eof = true
        this.finishIfComplete()
        return
    }
  }

  private isConverted(id: number | null): boolean {
    return this.plan.audio.find((a) => a.id === id)?.converted ?? false
  }

  /** Plays on without sound. A buffer that audio was meant to fill would hold the picture back for ever (a
   *  stream waits until every track has data), so it's removed, and nothing here waits for audio again. */
  private async dropAudio() {
    if (this.destroyed || this.audioId === null) return
    this.audioId = null
    this.audioFailed = true
    this.ready[1] = false
    this.inits[1] = null
    this.held = this.held.filter((f) => f.kind !== 1)
    await this.sink.remove(1)
    if (this.destroyed) return
    for (const listener of this.audioFailedListeners) listener()
    // The picture may have been waiting on the audio's init to open the buffers at all.
    if (!this.initialised) this.openBuffers()
    else this.finishIfComplete()
    this.changed()
  }

  private mimeFor(kind: BufferKind): string | null {
    const slot = this.inits[kind]
    if (!slot) return null
    const mime = `${kind === 0 ? 'video' : 'audio'}/mp4; codecs="${slot.codec}"`
    // The init segment's codec string is the exact one; fall back to the header's if this browser only knows that spelling.
    return typeSupported(mime) ? mime : kind === 0 ? (this.plan.video?.mime ?? mime) : (this.plan.audio.find((a) => a.id === this.audioId)?.mime ?? mime)
  }

  /** Creates SourceBuffers once every track in play has its init segment (all together the first time, so playback never starts with one missing). */
  private openBuffers() {
    this.opening = this.opening.then(async () => {
      const wanted: BufferKind[] = [...(this.plan.video ? [0 as const] : []), ...(this.audioId !== null ? [1 as const] : [])]
      if (this.destroyed || !wanted.every((kind) => this.inits[kind] || this.ready[kind])) return
      try {
        for (const kind of wanted) {
          const init = this.inits[kind]
          if (!init || this.ready[kind]) continue
          const mime = this.mimeFor(kind)!
          if (kind === 0) this.videoInit = init.data
          else this.soundFormat = soundFormat(new Uint8Array(init.data))
          if (!this.sink.has(kind)) this.sink.add(kind, mime)
          else {
            try {
              this.sink.retype(kind, mime)
            } catch {
              await this.sink.rebuild(kind, mime, this.videoInit)
            }
          }
          this.sink.append(kind, this.epoch, init.data, () => this.epoch)
          this.ready[kind] = true
          this.inits[kind] = null
        }
      } catch {
        this.fail('This browser can’t play this video. Try another source.')
        return
      }
      this.initialised = true
      const held = this.held
      this.held = []
      for (const f of held) if (f.epoch === this.epoch) this.sink.append(f.kind, f.epoch, f.data, () => this.epoch, f.end)
      this.finishIfComplete()
    })
  }

  /** Marks the stream complete once the whole file is read and every track has its buffer (ending it while audio is being rebuilt would cut the sound off). */
  private finishIfComplete() {
    const wanted: BufferKind[] = [...(this.plan.video ? [0 as const] : []), ...(this.audioId !== null ? [1 as const] : [])]
    if (this.eof && this.initialised && wanted.every((kind) => this.ready[kind])) this.sink.markComplete()
  }

  private takeCues(raw: { track: number; start: number; end: number; text: string }[]) {
    const touched = new Map<number, SubtitleCue[]>()
    for (const { track, start, end, text } of raw) {
      let entry = this.cues.get(track)
      if (!entry) this.cues.set(track, (entry = { list: [], seen: new Set(), listeners: new Set() }))
      // Reading the same stretch again after a seek sends the same cues; each shows once.
      const key = `${start}|${end}|${text}`
      if (entry.seen.has(key)) continue
      entry.seen.add(key)
      const cue = { start, end, text }
      entry.list.push(cue)
      let batch = touched.get(track)
      if (!batch) touched.set(track, (batch = []))
      batch.push(cue)
    }
    for (const [track, batch] of touched) for (const listener of this.cues.get(track)!.listeners) listener(batch)
  }

  // MARK: The playhead

  /** Everything this session buffers covers `time`, with `margin` seconds to spare (or up to the end of the file). */
  private covered(time: number, margin: number): boolean {
    const kinds: BufferKind[] = [...(this.plan.video ? [0 as const] : []), ...(this.audioId !== null ? [1 as const] : [])]
    if (!kinds.length || !kinds.every((kind) => this.ready[kind])) return false
    return kinds.every((kind) => {
      const end = this.sink.contiguousEnd(kind, time)
      return end !== null && (end >= time + margin || (this.eof && end >= this.duration - 0.5))
    })
  }

  /** Data begins a little after the playhead (the first frame sits a few frames after zero; the new sound after an audio switch begins at the
   *  switch): step over that gap rather than wait for the browser to, which it may not do when nothing more is coming. */
  private stepOverGap() {
    const video = this.element
    if (!video.buffered.length) return
    const first = video.buffered.start(0)
    // Safari can lose the first second it is given. Once this same run is in well past that, nothing is coming to fill it, and
    // waiting for it ended in "Couldn't Play".
    const lost = this.sink.idle && this.front !== null && this.front > first + 2
    const target = stepTarget(first, video.currentTime, video.readyState, 1, lost ? 3 : undefined)
    if (target !== null) video.currentTime = target
  }

  /** The first picture sits a few frames after zero. The playhead is moved there when the first fragment arrives, before it is appended,
   *  so the seek is waiting for data like any other seek. Left to `stepOverGap`, the seek comes at the moment the first data lands, and
   *  in WebKit that seek (with `play()` called inside it) can hang for good: `seeking` stays true, `seeked` never fires, the clock never runs. */
  private startWhereDataBegins(first: number) {
    const target = stepTarget(first, this.element.currentTime, this.element.readyState, 1)
    if (target !== null) this.element.currentTime = target
  }

  /** A dub or a commentary can stop before the film does. The browser plays only where it has both, so the picture would stand still until
   *  the whole film had been read. Where the picture is well ahead and the sound has run out, silence goes under it; sound that does turn
   *  up later is written over that. Safari stands still even once it has all been read, when the sound chosen has nothing at the playhead. */
  private fillSound() {
    if (this.audioId === null || !this.plan.video || !this.ready[0] || !this.ready[1] || this.front === null || !this.sink.idle) return
    const time = this.element.currentTime
    const from = this.sink.contiguousEnd(1, time) ?? Math.max(0, time - 0.05)
    // Up to the next sound there is: a track just switched to begins a moment after the playhead, and is not to be written over.
    const until = Math.min(this.sink.contiguousEnd(0, time) ?? 0, this.front, this.sink.nextStart(1, from) ?? Infinity)
    if (from - time > SOUND_LOW || until - from < (this.eof ? SOUND_SHORT : SOUND_MISSING) || !this.soundFormat) return
    const quiet = silence(this.soundFormat, this.lastSound && new Uint8Array(this.lastSound), from, until)
    if (quiet) this.sink.append(1, this.epoch, quiet.buffer, () => this.epoch, until)
  }

  private changed() {
    this.stepOverGap()
    this.fillSound()
    if (this.initialised && this.waiters.length) {
      this.waiters = this.waiters.filter((w) => {
        if (!this.covered(w.time, w.margin)) return true
        clearTimeout(w.timer)
        w.resolve()
        return false
      })
    }
    if (this.firstReady && this.initialised && this.sink.contiguousEnd(this.primary, this.restartAt) !== null) {
      this.firstReady()
      this.firstReady = null
    }
  }

  private whenCovered(time: number, margin = 0.05): Promise<void> {
    if (this.destroyed || this.covered(time, margin)) return Promise.resolve()
    return new Promise((resolve) => {
      // A stream that stalls shouldn't hang the caller: the player's own spinner takes over.
      const timer = setTimeout(() => {
        this.waiters = this.waiters.filter((w) => w.resolve !== resolve)
        resolve()
      }, READY_TIMEOUT_MS)
      this.waiters.push({ time, margin, resolve, timer })
    })
  }

  private stillClock = new StillClock()

  /** The element says nothing while it stands still, so what would set it going again is looked for here. */
  private beat() {
    const video = this.element
    if (video.paused || video.ended || video.seeking) return void this.stillClock.look(-1, false)
    if (video.readyState < 3) this.fillSound()
    const time = video.currentTime
    if (this.stillClock.look(time, video.readyState >= 3 && this.covered(time, SEEK_MARGIN))) video.currentTime = time + 0.01
  }

  private tick() {
    const video = this.element
    const time = video.currentTime
    this.send({ type: 'playhead', time })
    this.fillSound()
    this.sink.evict(time)
    if (this.pictureId !== null) this.pictureTracks.get(this.pictureId)?.trim(time)
    // Nearing the end of a buffered stretch that the worker isn't extending (after a seek back into old data): point it there.
    // The newest run can have reached EOF while an earlier buffered range still has a gap after it.
    if (this.front !== null && (!this.eof || (this.sink.idle && this.began !== null && time < this.began))) {
      const end = this.sink.contiguousEnd(this.primary, time)
      if (end !== null && end - time < REFILL_WITHIN && Math.abs(this.front - end) > 3) this.restart(end)
    }
  }

  /** Starts a new stream at `at`; everything queued from the old one is dropped. */
  private restart(at: number, extra: { audio?: { track: number; floor: number } } = {}) {
    this.epoch++
    this.sink.flush(this.epoch)
    this.sink.reopen()
    this.held = []
    this.began = this.front = null
    this.restartAt = at
    this.eof = false
    if (extra.audio) this.send({ type: 'audio', epoch: this.epoch, track: extra.audio.track, at, floor: extra.audio.floor, convert: this.isConverted(extra.audio.track) })
    else this.send({ type: 'seek', epoch: this.epoch, at })
  }

  /** Makes sure data for `time` is on its way: a no-op when it's buffered or the worker is about to get there. */
  private ensure(time: number) {
    if (!this.initialised) return
    this.send({ type: 'playhead', time })
    if (this.covered(time, SEEK_MARGIN)) return
    // The worker only reads forward. Its old start and end include media trimmed
    // behind the playhead, so waiting for it to send that media again would stall.
    if (this.sink.missingBehind(time)) return this.restart(time)
    const arriving = this.front === null
      ? time >= this.restartAt - 0.001 && time < this.restartAt + 2
      : this.began !== null && time >= this.began - 0.3 && time <= this.front + 4
    if (arriving && !this.eof) return
    if (this.eof && this.covered(time, 0)) return
    // The whole stretch was read before the buffers took it (a short file, or the start of one): it is queued, and will cover this.
    if (this.eof && (this.held.length > 0 || !this.sink.idle) && this.began !== null && this.front !== null && time >= this.began - 0.3 && time <= this.front) return
    this.restart(time)
  }

  // MARK: RemuxSession

  async seek(seconds: number): Promise<void> {
    const time = Math.min(Math.max(0, seconds), this.duration > 0 ? this.duration : Infinity)
    this.element.currentTime = time
    this.ensure(time)
    await this.whenCovered(time)
  }

  async selectAudio(id: number): Promise<void> {
    const track = this.plan.audio.find((a) => a.id === id)
    if (!track) throw new Error('That audio track isn’t in this file.')
    if (!track.playable) throw new Error('This browser can’t play that audio. Choose another track.')
    if (id === this.audioId) return
    const video = this.element
    const time = video.currentTime
    const floor = this.plan.video ? (this.sink.contiguousEnd(0, time) ?? 0) : 0
    this.audioId = id
    this.audioFailed = false
    this.lastSound = null
    this.ready[1] = false
    this.inits[1] = null
    // The old sound goes with its buffer; the picture stays, so there's no flash or re-seek.
    await this.sink.empty(1)
    this.restart(time, { audio: { track: id, floor } })
    await this.whenCovered(time, 0.2)
  }

  onSubtitleCues(trackId: number, listener: (cues: SubtitleCue[]) => void): () => void {
    let entry = this.cues.get(trackId)
    if (!entry) this.cues.set(trackId, (entry = { list: [], seen: new Set(), listeners: new Set() }))
    entry.listeners.add(listener)
    if (entry.list.length) listener(entry.list.slice())
    return () => entry.listeners.delete(listener)
  }

  onChapters(listener: (chapters: RemuxChapter[]) => void): () => void {
    this.chapterListeners.add(listener)
    if (this.chapters.length) listener(this.chapters)
    return () => this.chapterListeners.delete(listener)
  }

  selectPictures(trackId: number | null): void {
    if (this.destroyed || trackId === this.pictureId) return
    this.pictureId = trackId
    for (const id of [...this.pictureTracks.keys()]) if (id !== trackId) this.pictureTracks.delete(id)
    this.send({ type: 'picture', track: trackId ?? 0 })
  }

  pictureAt(time: number): PictureCue | null {
    return this.pictureId === null ? null : (this.pictureTracks.get(this.pictureId)?.at(time) ?? null)
  }

  get netStats(): NetStats | null {
    return this.stats
  }

  get conversion(): ConversionStats | null {
    return this.convertStats
  }

  get thumbnailsSupported(): boolean | null {
    return this.thumbsSupported
  }

  thumbnail(seconds: number): Promise<RemuxThumbnail | null> {
    if (this.destroyed || this.thumbsSupported === false || !this.plan?.video) return Promise.resolve(null)
    const id = ++this.thumbId
    return new Promise((resolve) => {
      this.thumbs.set(id, resolve)
      this.send({ type: 'thumb', id, time: Math.max(0, seconds) })
    })
  }

  private thumbDone(id: number, thumb: RemuxThumbnail | null) {
    const resolve = this.thumbs.get(id)
    if (!resolve) return thumb?.bitmap.close()
    this.thumbs.delete(id)
    resolve(thumb)
  }

  onStats(listener: (stats: NetStats) => void): () => void {
    this.statsListeners.add(listener)
    return () => this.statsListeners.delete(listener)
  }

  onError(listener: (message: string) => void): () => void {
    this.errorListeners.add(listener)
    const { stopped } = this
    if (stopped !== undefined) queueMicrotask(() => this.errorListeners.has(listener) && listener(stopped))
    return () => this.errorListeners.delete(listener)
  }

  onAudioFailed(listener: () => void): () => void {
    this.audioFailedListeners.add(listener)
    if (this.audioFailed) queueMicrotask(listener)
    return () => this.audioFailedListeners.delete(listener)
  }

  destroy() {
    if (this.destroyed) return
    this.destroyed = true
    for (const w of this.waiters) (clearTimeout(w.timer), w.resolve())
    this.waiters = []
    for (const cleanup of this.cleanups) cleanup()
    try {
      this.worker.postMessage({ type: 'destroy' } satisfies ToWorker)
    } catch {}
    this.worker.terminate()
    for (const resolve of this.thumbs.values()) resolve(null)
    this.thumbs.clear()
    this.sink.destroy()
    this.cues.clear()
    this.pictureTracks.clear()
    this.chapterListeners.clear()
    this.errorListeners.clear()
    this.audioFailedListeners.clear()
    this.statsListeners.clear()
  }
}

/** The file's host answers but sends no CORS headers, so a page can't read the bytes the remuxer
 *  needs. The browser's own player isn't bound by that, and may still play the file directly. */
export class BlockedError extends Error {
  constructor(message: string) {
    super(message)
    this.name = 'BlockedError'
  }
}

/** The file isn't Matroska at all (an MP4, say, or a page the server sent in its place). */
export class NotMatroskaError extends Error {
  constructor(
    message: string,
    /** What the first bytes say the file is (lib/media/sniff.ts), when they do. */
    readonly sniff?: string,
    /** The sound codecs of an MP4 whose moov was in those bytes. */
    readonly sound?: string[],
  ) {
    super(message)
    this.name = 'NotMatroskaError'
  }
}

/** What the universal engine's converted sound is encoded as in this browser: FLAC where MP4 carries it, else AAC; null when neither plays. */
const convertedAudio = () => convertedSoundFormat(typeSupported)

/** Plays any container through the universal FFmpeg engine (lib/media): the same session as `attachMatroska`, a different worker. */
export async function attachUniversal(video: HTMLVideoElement, url: string, options: RemuxOptions = {}): Promise<RemuxSession> {
  return attachMatroska(video, url, { ...options, engine: 'universal' })
}

export async function attachMatroska(video: HTMLVideoElement, url: string, options: RemuxOptions = {}): Promise<RemuxSession> {
  if (!remuxSupported()) throw new Error('This browser can’t play this kind of file. Try Safari, Chrome or Firefox, or another source.')
  const session = new Session(video, url, options)
  try {
    return await session.start()
  } catch (error) {
    session.destroy()
    throw error
  }
}
