import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import type { Source } from '../../lib/sources'
import type { DiagnosticEvent } from '../../lib/diagnostics'

const kept: DiagnosticEvent[] = []
vi.mock('../../lib/diagnostics', async (load) => ({ ...(await load<object>()), record: (e: DiagnosticEvent) => void kept.push(e) }))
const { errorCode, PlaybackLog, slowAfter } = await import('./playbackLog')
const { PlaybackError } = await import('./errors')

const source = { id: 'x', origin: 'addon', provider: 'Private Name', title: 'Secret.Film.2160p', url: 'https://host.example/t0ken/file', engine: 'native', resolution: '2160p', videoCodec: 'HEVC', hdr: ['DV'], sizeBytes: 60e9 } as unknown as Source
const video = { readyState: 0, networkState: 2 } as HTMLVideoElement

beforeEach(() => {
  vi.useFakeTimers()
  vi.stubGlobal('navigator', {})
  kept.length = 0
})
afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

it('reports a source that is given up on, with how far it got and nothing that names it', () => {
  const log = new PlaybackLog(source, video, 400, false, () => false)
  log.step('loadstart')
  vi.advanceTimersByTime(slowAfter)
  expect(kept.map((e) => e.k)).toEqual(['play.slow'])
  vi.advanceTimersByTime(10_000)
  log.end('closed')
  log.end('left')
  expect(kept.map((e) => e.k)).toEqual(['play.slow', 'play.giveup'])
  expect(kept[1]).toMatchObject({ n: { ms: 25_000, search_ms: 400, loadstart_ms: 0, ready: 0, network: 2, size_gb: 60 }, x: { engine: 'native-pending', source: 'addon', container: 'unnamed', picture: '2160p HEVC DV', why: 'closed' } })
  expect(kept[1]!.n).not.toHaveProperty('metadata_ms')
  for (const secret of ['Private', 'Secret', 'host.example', 't0ken']) expect(JSON.stringify(kept)).not.toContain(secret)
})

it('counts a stall, but not a wait after a jump or for the viewer', () => {
  const asked = new PlaybackLog(source, video, 0, true, () => true)
  vi.advanceTimersByTime(slowAfter)
  expect(kept).toEqual([])
  asked.playing()
  asked.waiting(true)
  vi.advanceTimersByTime(5000)
  asked.playing()
  asked.waiting(false)
  vi.advanceTimersByTime(3000)
  asked.playing()
  asked.end('closed')
  expect(kept.map((e) => e.k)).toEqual(['play.start', 'play.stall', 'play.end'])
  expect(kept[1]!.n!.ms).toBe(3000)
  expect(kept[2]!.n).toMatchObject({ stalls: 1 })
})

it('gives an error as a number, never its words', () => {
  expect(errorCode(new PlaybackError('host.example refused', 'whatever host.example said', 403))).toBe('http.403')
  expect(errorCode(new PlaybackError('x', 'MediaError 4: secret'))).toBe('MediaError 4')
  expect(errorCode(new PlaybackError('x', 'hls.js networkError: manifestLoadError'))).toBe('hls.js networkError: manifestLoadError')
  expect(errorCode(new PlaybackError('x', 'https://host.example'))).toBe('playback')
})
