import type { Source } from '../../lib/sources'
import { event, record } from '../../lib/diagnostics'
import { PlaybackError } from './errors'
import type { Engine } from './engine'

/** After this long with nothing on screen an opening is reported as slow, whatever becomes of it: a phone put down in the middle
 *  never says that it gave up. */
export const slowAfter = 15_000

/** An error as a number or a short name, never its words, which can hold a host. */
export function errorCode(error: unknown): string {
  if (error instanceof PlaybackError) {
    if (error.status) return `http.${error.status}`
    const known = /^MediaError \d|^hls\.js \w+: \w+/.exec(error.detail ?? '')
    return known ? known[0] : 'playback'
  }
  return error instanceof Error ? error.name : 'unknown'
}

type Outcome = 'closed' | 'another' | 'timeout' | 'left'

/** How one source opened, step by step, for Share Diagnostics. Steps are milliseconds from the moment it was asked for. */
export class PlaybackLog {
  private readonly began = performance.now()
  private readonly steps: Record<string, number> = {}
  private engine: Engine | null = null
  private stalledAt: number | undefined
  private stalls = 0
  private done = false
  started = false
  private readonly slow: ReturnType<typeof setTimeout>

  constructor(
    private readonly source: Source,
    private readonly video: HTMLVideoElement,
    /** Milliseconds between pressing Play and this source, spent finding it. */
    private readonly search: number,
    private readonly resumes: boolean,
    /** Ready, and waiting for the viewer to say where to start from. */
    private readonly asking: () => boolean,
  ) {
    this.slow = setTimeout(() => !this.started && !this.done && !this.asking() && record(event('play.slow', this.numbers(), this.codes())), slowAfter)
  }

  private since = () => performance.now() - this.began

  step(name: 'loadstart' | 'metadata' | 'data' | 'canplay') {
    this.steps[`${name}_ms`] ??= this.since()
  }

  opened(engine: Engine) {
    this.engine = engine
    this.steps.engine_ms ??= this.since()
  }

  private numbers(): Record<string, number | undefined> {
    const net = this.engine?.netStats?.()
    return {
      ms: this.since(),
      search_ms: this.search,
      ...this.steps,
      ready: this.video.readyState,
      network: this.video.networkState,
      size_gb: this.source.sizeBytes ? this.source.sizeBytes / 1e9 : undefined,
      mbps: net ? (net.bytesPerSecond * 8) / 1e6 : undefined,
    }
  }

  private codes(): Record<string, string | undefined> {
    const s = this.source
    const link = (navigator as Navigator & { connection?: { effectiveType?: string } }).connection?.effectiveType
    return {
      engine: this.engine ? this.engine.kind : `${s.engine}-pending`,
      source: s.origin,
      container: s.container ?? 'unnamed',
      picture: [s.resolution, s.videoCodec, s.hdr?.[0]].filter(Boolean).join(' '),
      route: this.engine?.viaProxy ? 'proxy' : 'direct',
      cached: s.cached === undefined ? undefined : s.cached ? 'yes' : 'no',
      resume: this.resumes ? 'yes' : 'no',
      converts: s.convertsVideo ? 'picture' : s.convertsAudio ? 'sound' : undefined,
      link,
    }
  }

  playing() {
    if (this.stalledAt !== undefined) {
      const ms = this.since() - this.stalledAt
      this.stalledAt = undefined
      if (ms >= 1000) {
        this.stalls++
        record(event('play.stall', { ...this.numbers(), ms }, this.codes()), 15_000)
      }
    }
    if (this.started || this.done) return
    this.started = true
    clearTimeout(this.slow)
    record(event('play.start', this.numbers(), this.codes()))
  }

  waiting(seeking: boolean) {
    // A wait after a jump is the jump.
    if (this.started && !seeking) this.stalledAt ??= this.since()
  }

  failed(error: unknown) {
    if (this.done) return
    this.finish()
    record(event('play.fail', this.numbers(), { ...this.codes(), error: errorCode(error), began: this.started ? 'yes' : 'no' }))
  }

  /** The source was left: before it showed anything it was given up on, after that the viewing ended. */
  end(why: Outcome) {
    if (this.done) return
    this.finish()
    if (!this.started) return record(event('play.giveup', this.numbers(), { ...this.codes(), why }), 0)
    const dropped = this.video.getVideoPlaybackQuality?.().droppedVideoFrames
    record(event('play.end', { seconds: this.since() / 1000, stalls: this.stalls, dropped }, this.codes()), 0)
  }

  private finish() {
    this.done = true
    clearTimeout(this.slow)
  }
}
