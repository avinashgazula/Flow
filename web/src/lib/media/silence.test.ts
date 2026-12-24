import { describe, expect, it } from 'vitest'
import { boxes, find, fragmentTimes } from './mp4'
import { lastFrame, silence, silentFrame, type SoundFormat } from './silence'

const format = (codec: string, channels = 2, more: Partial<SoundFormat> = {}): SoundFormat => ({ codec, channels, timescale: 48000, track: 2, bits: 16, block: 4096, ...more })

describe('a frame of silence', () => {
  it('is an empty AAC frame with one element for each part of the layout', () => {
    expect([...silentFrame(format('mp4a.40.2'), null)!.data]).toEqual([0x20, 0, 0, 0, 0, 0, 0x0e])
    expect(silentFrame(format('mp4a.40.2'), null)!.samples).toBe(1024)
    // HE-AAC's frames last twice as long: the track's own frames say so.
    expect(silentFrame(format('mp4a.40.5'), { data: new Uint8Array(9), duration: 2048 })!.samples).toBe(2048)
    expect(silentFrame(format('mp4a.40.2', 7), null)).toBeNull()
  })

  it('is a whole Dolby frame, at the one rate there is one for', () => {
    for (const codec of ['ac-3', 'ec-3'])
      for (const channels of [1, 2, 6, 8]) {
        const { data, samples } = silentFrame(format(codec, channels), null)!
        expect([data.length, data[0], data[1], samples]).toEqual([256, 0x0b, 0x77, 1536])
      }
    expect(silentFrame(format('ac-3', 2, { timescale: 44100 }), null)).toBeNull()
  })

  it('has a packet for each of surround Opus’s streams, all but the last with its length', () => {
    expect([...silentFrame(format('opus'), null)!.data]).toEqual([0xf8, 0xff, 0xfe])
    expect(silentFrame(format('opus', 6), null)!.data).toHaveLength(3 * 4 + 3)
    expect(silentFrame(format('opus'), null)!.samples).toBe(960)
  })

  it('keeps an MP3 frame’s header and size, without the checksum', () => {
    const own = new Uint8Array(384).fill(0x55)
    own.set([0xff, 0xfa, 0xb4, 0])
    const { data, samples } = silentFrame(format('mp3'), { data: own, duration: 1152 })!
    expect([data.length, samples, ...data.subarray(0, 5)]).toEqual([384, 1152, 0xff, 0xfb, 0xb4, 0, 0])
    expect(silentFrame(format('mp3'), null)).toBeNull()
  })

  it('is a FLAC block of the stream’s own size and depth', () => {
    const { data, samples } = silentFrame(format('flac', 6, { bits: 24, block: 4608 }), null)!
    expect(samples).toBe(4608)
    expect([...data.subarray(0, 7)]).toEqual([0xff, 0xf8, 0x70, 0x50, 0, 0x11, 0xff])
    expect(data).toHaveLength(8 + 6 * 4 + 2)
  })
})

describe('a fragment of silence', () => {
  it('fills the time asked for with whole frames, on the track it is for', () => {
    const quiet = silence(format('mp4a.40.2'), null, 6.24, 40.2)!
    const times = fragmentTimes(quiet, 48000)!
    expect(times.start).toBeCloseTo(6.24, 4)
    expect(times.end).toBeLessThanOrEqual(40.2)
    expect(times.end).toBeGreaterThan(40.17)
    expect(times.key).toBe(true)
    const [moof, mdat] = boxes(quiet)
    expect([moof!.type, mdat!.type, mdat!.end]).toEqual(['moof', 'mdat', quiet.length])
    const tfhd = find(quiet, 'moof/traf/tfhd')!
    expect(new DataView(quiet.buffer).getUint32(tfhd.body + 4)).toBe(2)
    expect([...lastFrame(quiet)!.data]).toEqual([0x20, 0, 0, 0, 0, 0, 0x0e])
  })

  it('begins right far into a long film', () => {
    expect(fragmentTimes(silence(format('opus'), null, 100_000, 100_010)!, 48000)!.start).toBeCloseTo(100_000, 4)
  })

  it('repeats the track’s last frame where no silence can be made', () => {
    const like = silence(format('mp4a.40.2'), null, 0, 1)!
    const quiet = silence(format('mystery'), like, 1, 2)!
    expect([...lastFrame(quiet)!.data]).toEqual([...lastFrame(like)!.data])
    expect(silence(format('mystery'), null, 1, 2)).toBeNull()
  })

  it('is nothing for less than a frame', () => {
    expect(silence(format('mp4a.40.2'), null, 1, 1.01)).toBeNull()
  })
})
