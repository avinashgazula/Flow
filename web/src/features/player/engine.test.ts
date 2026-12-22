import { describe, expect, it, vi } from 'vitest'
import { attachNative, attachSource } from './engine'

describe('attachNative', () => {
  it('removes the loadedmetadata seek listener on destroy before metadata fires', () => {
    const video = new EventTarget() as unknown as HTMLVideoElement & EventTarget
    const textTracks = new EventTarget() as unknown as TextTrackList & EventTarget
    Object.assign(video, {
      currentTime: 0,
      duration: 120,
      crossOrigin: null,
      src: '',
      textTracks,
      removeAttribute: vi.fn(),
      load: vi.fn(),
    })

    const engine = attachNative(
      video,
      { url: 'https://cdn.example.com/movie.mp4', title: 'Movie', provider: 'test' } as Parameters<typeof attachNative>[1],
      {
        startAt: 45,
        signal: new AbortController().signal,
        onTracks: () => {},
        onFatal: () => {},
        onAudioFailed: () => {},
      },
    )

    engine.destroy()
    video.dispatchEvent(new Event('loadedmetadata'))
    expect(video.currentTime).toBe(0)
  })
})

it.each(['playlist.m3u8?quality=auto', 'stream'])('opens native HLS without probing %s as MKV', async (path) => {
  vi.stubGlobal('navigator', { vendor: 'Apple Computer, Inc.' })
  vi.stubGlobal('location', { origin: 'https://media.example' })
  vi.stubGlobal('MediaSource', class {})
  const probe = vi.fn(() => false)
  vi.doMock('../../lib/remux', () => ({ remuxSupported: probe, attachMatroska: vi.fn(), attachUniversal: vi.fn() }))
  try {
    const video = Object.assign(new EventTarget(), {
      canPlayType: () => 'probably', textTracks: new EventTarget(), removeAttribute: vi.fn(), load: vi.fn(),
    }) as unknown as HTMLVideoElement
    const url = 'https://media.example/' + path
    const engine = await attachSource(video, { url, engine: path === 'stream' ? 'hls' : 'native' } as Parameters<typeof attachSource>[1], {
      signal: new AbortController().signal, onTracks: vi.fn(), onFatal: vi.fn(), onAudioFailed: vi.fn(),
    })
    expect(video.src).toBe(url)
    engine.destroy()
    expect(probe).not.toHaveBeenCalled()
  } finally {
    vi.doUnmock('../../lib/remux')
    vi.unstubAllGlobals()
  }
})

it('reads a link that names no container as MKV on an iPhone, which has only ManagedMediaSource', async () => {
  vi.stubGlobal('navigator', { vendor: 'Apple Computer, Inc.' })
  vi.stubGlobal('location', { origin: 'https://media.example' })
  vi.stubGlobal('ManagedMediaSource', class {})
  const matroska = vi.fn(() => Promise.reject(new DOMException('Enough seen', 'AbortError')))
  vi.doMock('../../lib/remux', () => ({ remuxSupported: () => true, attachMatroska: matroska, attachUniversal: vi.fn() }))
  vi.doMock('../../lib/audio/surround', () => ({ checkSurroundAudio: () => Promise.resolve(false) }))
  try {
    const video = Object.assign(new EventTarget(), {
      canPlayType: () => '', textTracks: new EventTarget(), removeAttribute: vi.fn(), load: vi.fn(),
    }) as unknown as HTMLVideoElement
    const options = { signal: new AbortController().signal, onTracks: vi.fn(), onFatal: vi.fn(), onAudioFailed: vi.fn() }
    const source = { url: 'https://media.example/play/8842', engine: 'native' } as Parameters<typeof attachSource>[1]
    await expect(attachSource(video, source, options)).rejects.toThrow('Enough seen')
    expect(matroska).toHaveBeenCalledOnce()
  } finally {
    vi.doUnmock('../../lib/remux')
    vi.doUnmock('../../lib/audio/surround')
    vi.unstubAllGlobals()
  }
})
