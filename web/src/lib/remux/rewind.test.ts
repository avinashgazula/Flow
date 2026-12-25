import { afterEach, expect, it, vi } from 'vitest'
import { attachMatroska } from './index'
import type { ToWorker } from './protocol'

// Exercise the real session and append queue. A long film is still being read when the
// browser discards played frames, unlike the short clips that reach EOF before a seek.
class Buffer extends EventTarget {
  full = false
  refuses = false
  start = 0
  end = 0
  get buffered() {
    return { length: this.end ? 1 : 0, start: () => this.start, end: () => this.end }
  }
  appendBuffer(data: ArrayBuffer) {
    if (this.full) throw new DOMException('Full', 'QuotaExceededError')
    if (this.refuses) throw new DOMException('Refused', 'EncodingError')
    if (data.byteLength) {
      const range = new Float64Array(data)
      this.start = range[0]!
      this.end = range[1]!
    }
    queueMicrotask(() => this.dispatchEvent(new Event('updateend')))
  }
  remove(_start: number, end: number) {
    queueMicrotask(() => {
      if (end >= this.end) {
        this.full = false
        this.end = 0
      } else this.start = end
      this.dispatchEvent(new Event('updateend'))
    })
  }
}

afterEach(() => {
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

async function film(ended = () => {}) {
  const buffers: Buffer[] = []
  const seeks: number[] = []
  class Source extends EventTarget {
    static isTypeSupported() { return true }
    readyState = 'open'
    constructor() {
      super()
      queueMicrotask(() => this.dispatchEvent(new Event('sourceopen')))
    }
    addSourceBuffer() {
      const buffer = new Buffer()
      buffers.push(buffer)
      return buffer
    }
    endOfStream() { ended() }
  }
  class Reader {
    onmessage!: (event: { data: unknown }) => void
    terminate() {}
    postMessage(message: ToWorker) {
      const send = (data: unknown) => this.onmessage({ data })
      if (message.type === 'open') {
        const tracks = [
          { type: 'video', id: 1, supported: true, codec: 'avc1.640028', codecId: 'V_MPEG4/ISO/AVC' },
          { type: 'audio', id: 2, supported: true, codec: 'mp4a.40.2', codecId: 'A_AAC', language: 'eng' },
        ]
        send({ type: 'header', json: JSON.stringify({ tracks, duration: 1800 }) })
      }
      if (message.type !== 'start' && message.type !== 'seek') return
      const { epoch, at } = message
      if (message.type === 'seek') seeks.push(at)
      for (const kind of [0, 1]) {
        if (message.type === 'start') send({ type: 'init', epoch, kind, codec: kind ? 'mp4a.40.2' : 'avc1.640028', data: new ArrayBuffer(0) })
        const end = at + 120
        send({ type: 'fragment', epoch, kind, key: true, start: at, end, data: new Float64Array([at, end]).buffer })
      }
      if (at + 120 >= 1800) send({ type: 'done', epoch })
    }
  }
  vi.stubGlobal('window', { MediaSource: Source })
  vi.stubGlobal('MediaSource', Source)
  vi.stubGlobal('navigator', { userAgent: 'Test' })
  vi.stubGlobal('Worker', Reader)
  vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:test')
  const video = Object.assign(new EventTarget(), {
    currentTime: 0, readyState: 4, removeAttribute() {}, load() {},
    buffered: { length: 0 },
  }) as unknown as HTMLVideoElement
  const session = await attachMatroska(video, 'https://example.test/movie.mkv')
  return { session, video, buffers, seeks }
}

it('refetches a discarded stretch once, including when only audio was trimmed', async () => {
  const { session, video, buffers, seeks } = await film()
  try {
    video.currentTime = 90
    video.dispatchEvent(new Event('timeupdate'))
    await vi.waitFor(() => expect(buffers[1]?.start).toBe(60))
    await session.seek(75)
    expect(seeks).toEqual([])
    const ready = session.seek(10)
    video.dispatchEvent(new Event('seeking'))
    expect(seeks).toEqual([10])
    await ready
    expect(buffers[1]?.start).toBe(10)
  } finally {
    session.destroy()
  }
})

it('makes room for a rewind when the entire full buffer lies ahead of the playhead', async () => {
  const { session, buffers, seeks } = await film()
  try {
    for (const buffer of buffers) {
      buffer.start = 60
      buffer.full = true
    }
    await session.seek(10)
    expect(seeks).toEqual([10])
    expect(buffers.map((b) => b.start)).toEqual([10, 10])
  } finally {
    session.destroy()
  }
})

it('honours a second click before the first replacement has finished appending', async () => {
  const { session, video, seeks } = await film()
  try {
    const first = session.seek(300)
    const second = session.seek(200)
    video.dispatchEvent(new Event('seeking'))
    await second
    expect(seeks).toEqual([300, 200])
    expect(video.currentTime).toBe(200)
    session.destroy()
    await first
  } finally {
    session.destroy()
  }
})

it('rechecks a seek that landed just before the browser finished trimming', async () => {
  const { session, video, buffers, seeks } = await film()
  try {
    video.currentTime = 90
    video.dispatchEvent(new Event('timeupdate'))
    await session.seek(10)
    await vi.waitFor(() => expect(seeks).toEqual([10]))
    expect(buffers[1]?.start).toBe(10)
  } finally {
    session.destroy()
  }
})

it('refills an earlier buffered range even if the latest read reached the end of the film', async () => {
  const { session, video, buffers, seeks } = await film()
  try {
    await session.seek(1680)
    // The browser kept a separate earlier stretch. Play through its last few seconds.
    for (const buffer of buffers) {
      buffer.start = 60
      buffer.end = 120
    }
    await session.seek(116)
    expect(seeks).toEqual([1680])
    video.dispatchEvent(new Event('timeupdate'))
    expect(seeks).toEqual([1680, 120])
  } finally {
    session.destroy()
  }
})

it('never calls a film complete when the browser refused some of it, and says so to a listener that comes later', async () => {
  vi.spyOn(console, 'warn').mockImplementation(() => {})
  const ended = vi.fn()
  const { session, buffers } = await film(ended)
  try {
    buffers[1]!.refuses = true
    // The last stretch: the reader says it is done as soon as this has been handed over.
    void session.seek(1700)
    const said = vi.fn()
    await new Promise((resolve) => setTimeout(resolve, 30))
    session.onError(said)
    await vi.waitFor(() => expect(said).toHaveBeenCalledOnce())
    expect(said.mock.calls[0]![0]).toMatch(/Try another source/)
    expect(ended).not.toHaveBeenCalled()
    // The same place again, and this time it is taken.
    buffers[1]!.refuses = false
    void session.seek(1690)
    await vi.waitFor(() => expect(ended).toHaveBeenCalled())
  } finally {
    session.destroy()
  }
})
