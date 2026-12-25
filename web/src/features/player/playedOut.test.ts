import { expect, it, vi } from 'vitest'
import { whenPlayedOut } from './playedOut'

const film = (ranges: [number, number][], currentTime = 0) =>
  Object.assign(new EventTarget(), {
    currentTime,
    buffered: { get length() { return ranges.length }, start: (i: number) => ranges[i]![0], end: (i: number) => ranges[i]![1] },
  }) as unknown as HTMLVideoElement

it('lets what is loaded play before saying nothing more is coming, and says it once', () => {
  const video = film([[0.08, 40]])
  const say = vi.fn()
  whenPlayedOut(video, say)
  video.currentTime = 20
  video.dispatchEvent(new Event('timeupdate'))
  expect(say).not.toHaveBeenCalled()
  video.currentTime = 39.9
  video.dispatchEvent(new Event('waiting'))
  video.dispatchEvent(new Event('timeupdate'))
  expect(say).toHaveBeenCalledOnce()
})

it('says it at once when nothing is loaded here, and after a jump to where nothing is', () => {
  const say = vi.fn()
  whenPlayedOut(film([]), say)
  expect(say).toHaveBeenCalledOnce()
  const video = film([[0, 40]])
  whenPlayedOut(video, say)
  video.currentTime = 300
  video.dispatchEvent(new Event('seeking'))
  expect(say).toHaveBeenCalledTimes(2)
})

it('says nothing once the player has moved on', () => {
  const video = film([[0, 40]])
  const say = vi.fn()
  whenPlayedOut(video, say)()
  video.currentTime = 40
  video.dispatchEvent(new Event('waiting'))
  expect(say).not.toHaveBeenCalled()
})
