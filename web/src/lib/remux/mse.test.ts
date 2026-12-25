import { describe, expect, it } from 'vitest'
import { claimTrusted, rangeEndAt, stepTarget, StillClock } from './mse'

describe('which MediaSource answers are believed', () => {
  const firefox = 'Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0'
  const chrome = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/153.0 Safari/537.36'
  it('does not believe Firefox about MP3 in MP4, in any of its spellings', () => {
    for (const mime of ['audio/mp4; codecs="mp3"', 'audio/mp4; codecs="mp4a.6B"', 'audio/mp4; codecs="mp4a.69"']) expect(claimTrusted(mime, firefox)).toBe(false)
  })
  it('believes it about everything else, and believes other browsers about MP3', () => {
    expect(claimTrusted('audio/mp4; codecs="mp4a.40.2"', firefox)).toBe(true)
    expect(claimTrusted('audio/mp4; codecs="flac"', firefox)).toBe(true)
    expect(claimTrusted('audio/mp4; codecs="mp3"', chrome)).toBe(true)
  })
})

const ranges = (...list: [number, number][]) => ({ length: list.length, start: (i: number) => list[i]![0], end: (i: number) => list[i]![1] })

describe('which buffered range holds a time', () => {
  it('finds the range a time is inside, and its end', () => {
    expect(rangeEndAt(ranges([0, 10], [20, 30]), 5)).toBe(10)
    expect(rangeEndAt(ranges([0, 10], [20, 30]), 25)).toBe(30)
    expect(rangeEndAt(ranges([0, 10]), 15)).toBeNull()
  })

  it('lets the first frame sit a little after zero', () => {
    // A film's first picture is a few frames in: time zero is still "buffered".
    expect(rangeEndAt(ranges([0.2, 8]), 0)).toBe(8)
  })

  it('does not count a range that begins well after the time, away from the start of the film', () => {
    // After an audio switch the new sound begins at 1.10; 0.80 is before it, so the sound there is not buffered.
    expect(rangeEndAt(ranges([1.1, 8.2]), 0.8)).toBeNull()
    expect(rangeEndAt(ranges([30, 40]), 29.7)).toBeNull()
  })

  it('still forgives the small gaps between fragments', () => {
    expect(rangeEndAt(ranges([30.05, 40]), 30)).toBe(40)
  })
})

describe('stepping over the gap before the first picture', () => {
  it('moves to where data begins when it is a few frames after the playhead and nothing is showing yet', () => {
    expect(stepTarget(0.2, 0, 0, 0)).toBe(0.2)
    expect(stepTarget(0.2, 0, 1, 1)).toBe(0.2)
  })
  it('stays put once the element has data to show, so a playing film is never seeked', () => {
    expect(stepTarget(0.2, 0, 2, 1)).toBeNull()
    expect(stepTarget(0.2, 0, 1, 0)).toBeNull()
  })
  it('stays put when data begins at or before the playhead, or a long way after it', () => {
    expect(stepTarget(0, 0, 0, 0)).toBeNull()
    expect(stepTarget(10, 20, 0, 0)).toBeNull()
    expect(stepTarget(0.9, 0, 0, 1)).toBeNull()
    // Unless what is missing is known not to be coming.
    expect(stepTarget(1.07, 0, 1, 1, 3)).toBe(1.07)
    expect(stepTarget(4, 0, 1, 1, 3)).toBeNull()
  })
})

describe('a clock that stands still', () => {
  it('is noticed once, after a few looks, and again the next time it stops', () => {
    const clock = new StillClock(3)
    expect([1, 2, 3, 3, 3, 3, 3].map((t) => clock.look(t, true))).toEqual([false, false, false, false, false, true, false])
    expect([3.01, 3.01, 3.01, 3.01].map((t) => clock.look(t, true))).toEqual([false, false, false, true])
  })
  it('is left alone while there is nothing to play yet', () => {
    const clock = new StillClock(2)
    expect([5, 5, 5].map((t) => clock.look(t, false))).toEqual([false, false, false])
    expect([5, 5].map((t) => clock.look(t, true))).toEqual([false, true])
  })
})
