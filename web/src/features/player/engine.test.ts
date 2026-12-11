import { describe, expect, it, vi } from 'vitest'
import { attachNative } from './engine'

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
