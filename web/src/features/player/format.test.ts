import { describe, expect, it } from 'vitest'
import { channelsLabel, clock, codecName, endLabel, episodeLine, fileSize, speedLabel, speeds, trackLabel } from './format'

describe('clock & endLabel', () => {
  it('formats minutes:seconds and hours:minutes:seconds', () => {
    expect(clock(0)).toBe('0:00')
    expect(clock(-5)).toBe('0:00')
    expect(clock(Number.NaN)).toBe('0:00')
    expect(clock(Number.POSITIVE_INFINITY)).toBe('0:00')
    expect(clock(245)).toBe('4:05')
    expect(clock(3733)).toBe('1:02:13')
  })

  it('formats remaining or total end labels', () => {
    expect(endLabel('remaining', 100, Number.NaN)).toBe('--:--')
    expect(endLabel('total', 100, 3600)).toBe('1:00:00')
    expect(endLabel('remaining', 120, 600)).toBe('−8:00')
    expect(endLabel('remaining', 700, 600)).toBe('−0:00')
  })
})

describe('episodeLine', () => {
  it('formats episode codes with or without title', () => {
    expect(episodeLine(undefined, 1, 'Pilot')).toBeUndefined()
    expect(episodeLine(1, undefined, 'Pilot')).toBeUndefined()
    expect(episodeLine(1, 2)).toBe('S1 E2')
    expect(episodeLine(1, 2, 'Pilot')).toBe('S1 E2 · Pilot')
  })
})

describe('channelsLabel & trackLabel', () => {
  it('formats standard and arbitrary channel counts', () => {
    expect(channelsLabel()).toBeUndefined()
    expect(channelsLabel(0)).toBeUndefined()
    expect(channelsLabel('abc')).toBeUndefined()
    expect(channelsLabel(1)).toBe('Mono')
    expect(channelsLabel(2)).toBe('Stereo')
    expect(channelsLabel('6')).toBe('5.1')
    expect(channelsLabel(8)).toBe('7.1')
    expect(channelsLabel(10)).toBe('10 channels')
  })

  it('prefers readable language names over generic track labels and notes forced/surround', () => {
    expect(trackLabel({ name: 'stream_5', language: 'en' })).toBe('English')
    expect(trackLabel({ name: 'Track 2', language: 'ja', forced: true })).toBe('Japanese (Forced)')
    expect(trackLabel({ name: 'en', language: 'en', channels: 2 })).toBe('English')
    expect(trackLabel({ name: 'Commentary', language: 'en', channels: 6 })).toBe('Commentary · 5.1')
    expect(trackLabel({ name: 'Spanish Forced', language: 'es', forced: true })).toBe('Spanish Forced')
    expect(trackLabel({})).toBe('Unknown')
  })
})

describe('speeds, fileSize & codecName', () => {
  it('formats playback speed labels', () => {
    expect(speeds).toContain(1)
    expect(speedLabel(1)).toBe('Normal')
    expect(speedLabel(1.5)).toBe('1.5×')
  })

  it('formats file sizes in MB or GB', () => {
    expect(fileSize()).toBeUndefined()
    expect(fileSize(0)).toBeUndefined()
    expect(fileSize(50 * 1024 * 1024)).toBe('50 MB')
    expect(fileSize(2.4 * 1024 ** 3)).toBe('2.4 GB')
    expect(fileSize(14.6 * 1024 ** 3)).toBe('15 GB')
  })

  it('maps codec strings to readable names', () => {
    expect(codecName(undefined)).toBeUndefined()
    expect(codecName('hvc1.2.4.L153.B0')).toBe('HEVC')
    expect(codecName('hev1.1.6.L150')).toBe('HEVC')
    expect(codecName('dvh1.05.06')).toBe('HEVC')
    expect(codecName('dvhe.08.06')).toBe('HEVC')
    expect(codecName('avc1.640028')).toBe('H.264')
    expect(codecName('av01.0.08M.08')).toBe('AV1')
    expect(codecName('vp09.00.41.08')).toBe('VP9')
    expect(codecName('vp9')).toBe('VP9')
    expect(codecName('mp4a.40.2')).toBeUndefined()
  })
})
