/* Silence for a sound track that stops before the film does (a dub, a commentary). A browser plays only where it has both picture and
   sound, so the picture would stand still at the end of the sound. The app does the same (FlowKit's SilentAudio). */
import { boxes, find, readInit } from './mp4'

export interface SoundFormat {
  codec: string
  channels: number
  timescale: number
  /** The track's number in its own init segment. */
  track: number
  /** FLAC only: bits in a sample and samples in a block, from its STREAMINFO. */
  bits: number
  block: number
}

/** What silence has to match, read from a sound track's init segment. */
export function soundFormat(init: Uint8Array): SoundFormat | null {
  const track = readInit(init)
  if (!track) return null
  const format: SoundFormat = { codec: track.codec || track.entry, channels: track.channels, timescale: track.timescale, track: 1, bits: 16, block: 4096 }
  const tkhd = find(init, 'moov/trak/tkhd')
  // The times before the number are twice as long in version 1.
  if (tkhd) format.track = new DataView(init.buffer, init.byteOffset).getUint32(tkhd.body + (init[tkhd.body] === 1 ? 20 : 12))
  const stsd = find(init, 'moov/trak/mdia/minf/stbl/stsd')
  const entry = stsd && boxes(init, stsd.body + 8, stsd.end)[0]
  const info = entry && boxes(init, entry.body + 28, entry.end).find((b) => b.type === 'dfLa')
  if (info && info.end - info.body >= 42) {
    const at = info.body + 8 // the box's version and flags, the metadata block's header
    format.block = (init[at + 2]! << 8) | init[at + 3]!
    format.channels = ((init[at + 12]! >> 1) & 7) + 1
    format.bits = (((init[at + 12]! & 1) << 4) | (init[at + 13]! >> 4)) + 1
  }
  return format
}

/** One frame with no sound in it, and how many samples it lasts. `like` is a frame of the track. Null where none can be made. */
export function silentFrame(format: SoundFormat, like: { data: Uint8Array; duration: number } | null): { data: Uint8Array; samples: number } | null {
  const { channels, timescale } = format
  const codec = format.codec.toLowerCase()
  if (codec === 'mp4a.6b' || codec === 'mp4a.69' || codec === 'mp3' || codec === '.mp3') return like && mp3(like)
  if (codec.startsWith('mp4a')) {
    const data = aac(channels)
    return data && { data, samples: like?.duration || 1024 }
  }
  if (codec === 'ac-3' || codec === 'ec-3') {
    if (timescale !== 48000) return null
    const frames = codec === 'ac-3' ? AC3 : EAC3
    return { data: Uint8Array.from(atob(frames[channels > 2 ? 6 : channels === 2 ? 2 : 1]), (c) => c.charCodeAt(0)), samples: 1536 }
  }
  if (codec === 'opus') return { data: opus(channels), samples: (timescale * 20) / 1000 }
  if (codec === 'flac') return { data: flac(format), samples: format.block }
  return null
}

/** Each channel's element with nothing in it: no gain, no bands, no tools. */
function aac(channels: number): Uint8Array | null {
  // Which elements a channel layout has, in order: a single channel (0), a pair (1), the low frequencies (3).
  const layouts: Record<number, number[]> = { 1: [0], 2: [1], 3: [0, 1], 4: [0, 1, 0], 5: [0, 1, 1], 6: [0, 1, 1, 3], 8: [0, 1, 1, 1, 3] }
  const elements = layouts[channels]
  if (!elements) return null
  let bits = ''
  const tags: Record<number, number> = {}
  for (const element of elements) {
    const tag = tags[element] ?? 0
    tags[element] = tag + 1
    bits += element.toString(2).padStart(3, '0') + tag.toString(2).padStart(4, '0')
    if (element === 1) bits += '0' // the pair's two windows are their own
    bits += '0'.repeat(element === 1 ? 44 : 22) // gain, a long window with no bands, no tools
  }
  bits += '111'
  const out = new Uint8Array(Math.ceil(bits.length / 8))
  for (let i = 0; i < bits.length; i++) if (bits[i] === '1') out[i >> 3]! |= 0x80 >> (i & 7)
  return out
}

/** The track's own frame header with nothing after it: no side information means no sound. */
function mp3(like: { data: Uint8Array; duration: number }): { data: Uint8Array; samples: number } | null {
  const { data, duration } = like
  if (data.length <= 40 || data[0] !== 0xff || (data[1]! & 0xe0) !== 0xe0 || !(duration > 0)) return null
  const out = new Uint8Array(data.length)
  // The low bit of the second byte says there is no checksum, which would no longer be right.
  out.set([0xff, data[1]! | 1, data[2]!, data[3]!])
  return { data: out, samples: duration }
}

/** Twenty milliseconds of Opus silence. Surround is several streams in one packet, all but the last with their length in front. */
function opus(channels: number): Uint8Array {
  const streams = channels <= 2 ? 1 : ({ 3: 2, 4: 2, 5: 3, 6: 4, 7: 5, 8: 5 }[channels] ?? 1)
  return Uint8Array.from([...Array.from({ length: streams - 1 }, () => [0xf8, 2, 0xff, 0xfe]).flat(), 0xf8, 0xff, 0xfe])
}

/** A block of zeros in the stream's own depth. */
function flac({ channels, bits, block }: SoundFormat): Uint8Array {
  // Sync, fixed blocks; the size written out below; the rate and depth "as the stream says"; frame number 0.
  const head = [0xff, 0xf8, 0x70, (channels - 1) << 4, 0, (block - 1) >> 8, (block - 1) & 0xff]
  head.push(crc(head, 8, 0x07))
  // Each channel: a constant subframe, whose one value is 0.
  const out = [...head, ...new Array<number>(Math.ceil((channels * (8 + bits)) / 8)).fill(0)]
  const sum = crc(out, 16, 0x8005)
  return Uint8Array.from([...out, sum >> 8, sum & 0xff])
}

function crc(bytes: number[], width: 8 | 16, polynomial: number): number {
  const top = 1 << (width - 1)
  const mask = width === 8 ? 0xff : 0xffff
  let value = 0
  for (const byte of bytes) {
    value ^= byte << (width - 8)
    for (let i = 0; i < 8; i++) value = (value & top ? (value << 1) ^ polynomial : value << 1) & mask
  }
  return value
}

/** The last frame of a sound fragment (moof + mdat), with its length in samples. */
export function lastFrame(fragment: Uint8Array): { data: Uint8Array; duration: number } | null {
  const view = new DataView(fragment.buffer, fragment.byteOffset, fragment.byteLength)
  const moof = boxes(fragment).find((b) => b.type === 'moof')
  const traf = moof && boxes(fragment, moof.body, moof.end).find((b) => b.type === 'traf')
  const kids = traf ? boxes(fragment, traf.body, traf.end) : []
  const tfhd = kids.find((b) => b.type === 'tfhd')
  if (!moof || !tfhd) return null
  const defaults = view.getUint32(tfhd.body) & 0xffffff
  let at = tfhd.body + 8 + (defaults & 0x1 ? 8 : 0) + (defaults & 0x2 ? 4 : 0)
  const defaultDuration = defaults & 0x8 ? view.getUint32(at) : 0
  if (defaults & 0x8) at += 4
  const defaultSize = defaults & 0x10 ? view.getUint32(at) : 0

  let last: { data: Uint8Array; duration: number } | null = null
  let next = moof.end + 8 // the first byte inside the mdat that follows
  for (const trun of kids.filter((b) => b.type === 'trun')) {
    const flags = view.getUint32(trun.body) & 0xffffff
    const count = view.getUint32(trun.body + 4)
    let p = trun.body + 8
    const read = (flag: number, otherwise: number) => {
      if (!(flags & flag)) return otherwise
      p += 4
      return view.getUint32(p - 4)
    }
    if (flags & 0x1) next = moof.start + view.getInt32(p)
    read(0x1, 0)
    read(0x4, 0)
    for (let i = 0; i < count; i++) {
      const duration = read(0x100, defaultDuration)
      const size = read(0x200, defaultSize)
      read(0x400, 0)
      read(0x800, 0)
      if (size > 0 && next + size <= fragment.length) last = { data: fragment.subarray(next, next + size), duration }
      next += size
    }
  }
  return last
}

/** A fragment of silence from `from` until `until` (seconds). `fragment` is one of the track's own, when there has been one. Null where
 *  none can be made. */
export function silence(format: SoundFormat, fragment: Uint8Array | null, from: number, until: number): Uint8Array<ArrayBuffer> | null {
  const like = fragment && lastFrame(fragment)
  // With no silence in this format, the track's last frame is what a film's sound has faded out to.
  const frame = silentFrame(format, like) ?? (like && like.duration > 0 ? { data: like.data, samples: like.duration } : null)
  if (!frame || !(format.timescale > 0)) return null
  const start = Math.max(0, Math.round(from * format.timescale))
  const count = Math.floor((until * format.timescale - start) / frame.samples)
  if (count < 1) return null

  const words = (...values: number[]) => {
    const out = new Uint8Array(values.length * 4)
    const view = new DataView(out.buffer)
    values.forEach((v, i) => view.setUint32(i * 4, v >>> 0))
    return out
  }
  const box = (type: string, ...parts: Uint8Array[]) => {
    const out = new Uint8Array(8 + parts.reduce((n, part) => n + part.length, 0))
    out.set(words(out.length))
    out.set(Uint8Array.from(type, (c) => c.charCodeAt(0)), 4)
    let to = 8
    for (const part of parts) {
      out.set(part, to)
      to += part.length
    }
    return out
  }
  // Every frame is the same, so their length, size and "stands alone" are said once.
  const header = (offset: number) =>
    box(
      'moof',
      box('mfhd', words(0, 1)),
      box(
        'traf',
        box('tfhd', words(0x020038, format.track, frame.samples, frame.data.length, 0x02000000)),
        box('tfdt', words(0x01000000, Math.floor(start / 4294967296), start % 4294967296)),
        box('trun', words(0x000001, count, offset)),
      ),
    )
  const head = header(header(0).length + 8)
  const out = new Uint8Array(head.length + 8 + count * frame.data.length)
  out.set(head)
  out.set(words(8 + count * frame.data.length), head.length)
  out.set(Uint8Array.from('mdat', (c) => c.charCodeAt(0)), head.length + 4)
  for (let i = 0; i < count; i++) out.set(frame.data, head.length + 8 + i * frame.data.length)
  return out
}

// A frame of silence as FFmpeg encodes it at 48 kHz and 64 kb/s, for one, two and six channels.
const AC3 = {
  1: 'C3eQMQhAL4QpQ/51fPnz58+fPnz58+fPnz58+fPnz58+fPnz58+fPnz58+fPjL/BEAAAAA2vnz58222228ePHjx48ePHjx48btttvnzWtSgAAAAAbXz58+bbbbbePHjx48ePHjx48eN2223z5rWpQAAAAANr58+fNttttvHjx48ePHjx48ePG7bbb581rUoAAAAAG18+fPm22223jx48ePHjx48ePHjdttt8+a1qUAAAAADa+fPnzbbbbbx48ePHjx48ePHjxu222+fNa1KAAAAABtfPnz5ttttt48ePHjx48ePHjx43bbbfPmtakAAAAAAAAAAAAAAAAAAAAABLCg==',
  2: 'C3e0nghAQ+EG8AEICAghAQEEVx8+fPnz58+fPnz7/nV8+fPnz58+fPj/nV8+fPnz58+fPjL/AkSJIAAAAAG18+fPm222228ePAAAAA2vnz58222223jx4YAAAAAABtfPnz5tttttvHjwAAAANr58+fNttttt48eGAAAAAAAbXz58+bbbbbbx48AAAADa+fPnzbbbbbePHhgAAAAAAG18+fPm222228ePAAAAA2vnz58222223jx4YAAAAAABtfPnz5tttttvHjwAAAANr58+fNttttt48eGAAAAAAAbXz58+bbbbbbx48AAAADa+fPnzbbbbbePHgAAAAAAAAADiVg==',
  6: 'C3dDuQhA6/hAPv4AQgICCEBAQQgICCEBAQQgICBVXj58+fPnz58+fPn3/Or58+fPnz58+fH/Or58+fPnz58+fH/Or58+fPnz58+fH/Or58+fPnz58+fH/Or58+fPnz58+fH/OuX9tIkSJEiRJAAHeNa0B2tAd41oDta0B3jWgOD4AAAAB3jWtAdrQHeNaA7WtAd41oDg+AAAAAd41rQHa0B3jWgO1rQHeNaA4PgAAAAHeNa0B2tAd41oDta0B3jWgOD4AAAAB3jWtAdrQHeNaA7WtAd41oDg+AAAAAd41rQHa0B3jWgO1rQHeNaA4AAAAAAAAAAAAAAAAAAAAABslA==',
}
const EAC3 = {
  1: 'C3cAfzKHwAAACDAh/zq+fPnz58+fPnz58+fPnz58+fPnz58+fPnz58+fPnz58+fAAAAAN8+fPm222228ePHjx48ePHjx48eNttvnjWta1rWtaAAAAA3z58+bbbbbbx48ePHjx48ePHjx4222+eNa1rWta1oAAAADfPnz5tttttvHjx48ePHjx48ePHjbbb541rWta1rWgAAAAN8+fPm222228ePHjx48ePHjx48eNttvnjWta1rWtaAAAAA3z58+bbbbbbx48ePHjx48ePHjx4222+eNa1rWta1oAAAADfPnz5tttttvHjx48ePHjx48ePHjbbb541rWta1rWgDTfw==',
  2: 'C3cAfzSHwAAgAAAAQYAABAQEAQEBAY+fPnz58+fPnz59/zq+fPnz58+fPnx/zq+fPnz58+fPnwAAAAADfPnz5tttttvHjx48AAAADfPnzJtttttvHjx48AAAAABvnz58222223jx48eAAAABvnz5k222223jx48eAAAAAA3z58+bbbbbbx48ePAAAAA3z58ybbbbbbx48ePAAAAAAb58+fNttttt48ePHgAAAAb58+ZNttttt48ePHgAAAAAN8+fPm222228ePHjwAAAAN8+fMm222228ePHjwAAAAAG+fPnzbbbbbePHjx4AAAAG+fPmTbbbbbePHjx4AAAAADODg==',
  6: 'C3cAfz+HwAAgAAAAAgAAAANwHwAEBAQBAQEAQEBAEBAQBAQEGPnz58+fPnz58+ff86vnz58+fPnz58f86vnz58+fPnz58f86vnz58+fPnz58f86vnz58+fPnz58f86vnz58+fPnz58f86gAAHjWtaAA1rQAHjWtAAa1rQAHjWtAAAAADxrWtAAa1oADxrWgANa1oADxrWgAAAAB41rWgANa0AB41rQAGta0AB41rQAAAAA8a1rQAGtaAA8a1oADWtaAA8a1oAAAAAeNa1oADWtAAeNa0ABrWtAAeNa0AAAAAPGta0ABrWgAPGtaAA1rWgAPGtaAAAAAAAAAAAADrYA==',
}
