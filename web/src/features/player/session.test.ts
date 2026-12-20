import { afterEach, describe, expect, it, vi } from 'vitest'
import type { Source } from '../../lib/sources'
import type { Episode } from '../../lib/tmdb/types'
import { compatibleCut, matchSource, nextEpisode, nextSource, recoveryPoint, resolutionHeight, resumePosition, reusableSource, shouldResume, titleChoices } from './session'

const src = (id: string, extra: Partial<Source> = {}): Source => ({ id, origin: 'addon', provider: 'P', title: id, url: `https://x/${id}`, engine: 'native', resolution: '1080p', ...extra }) as Source
const ep = (number: number, airDate?: string): Episode => ({ id: number, season: 1, number, name: `E${number}`, overview: '', airDate })
const progress = (position: number, duration: number, episode?: { season: number; episode: number }) => ({ key: 'k', item: {} as never, position, duration, updatedAt: 0, episode })

describe('shouldResume', () => {
  it('offers a position that is neither zero nor near the end', () => {
    expect(shouldResume(0, 100)).toBe(false)
    expect(shouldResume(40, 100)).toBe(true)
    expect(shouldResume(75, 100)).toBe(false)
    expect(shouldResume(40, Number.NaN)).toBe(true)
  })
})

describe('mid-stream recovery', () => {
  const last = { position: 140, duration: 3600 }

  it('captures the exact element time even after a backward seek, falling back if the clock was lost', () => {
    expect(recoveryPoint(42.75, 3600, last)).toEqual({ ...last, position: 42.75 })
    expect(recoveryPoint(0, NaN, last)).toEqual(last)
    expect(recoveryPoint(NaN, NaN, last)).toEqual(last)
    expect(recoveryPoint(3580, 3600, last)).toBeUndefined()
    expect(recoveryPoint(90, Infinity, { position: 0, duration: NaN })).toBeUndefined()
  })

  it('rejects different cuts, unknown timelines and seeks too near the new end', () => {
    expect(compatibleCut(last, 3605)).toBe(true)
    for (const d of [3500, 3750, Infinity, NaN]) expect(compatibleCut(last, d)).toBe(false)
    expect(compatibleCut({ ...last, position: 3569 }, 3598)).toBe(false)
    expect(compatibleCut({ position: 12, duration: 120 }, 130)).toBe(false)
  })

  it('skips aliases, unsupported and over-limit sources and stops when exhausted', () => {
    const list = [src('a'), src('alias', { url: 'https://x/a' }), src('bad', { unsupported: 'Codec' }), src('big', { resolution: '2160p' }), src('b')]
    const options = { playableOnly: true, maxHeight: 1080, triedURLs: new Set(['https://x/a']) }
    expect(nextSource(list, list[0], new Set(['a']), options)?.id).toBe('b')
    expect(nextSource(list, list[4], new Set(['a', 'b']), options)).toBeUndefined()
  })
})

describe('resumePosition', () => {
  it('uses the library for the same episode only', () => {
    expect(resumePosition(progress(120, 3000, { season: 1, episode: 2 }), { season: 1, episode: 2 })).toBe(120)
    expect(resumePosition(progress(120, 3000, { season: 1, episode: 2 }), { season: 1, episode: 3 })).toBeUndefined()
  })
  it('prefers the later of library and server', () => {
    expect(resumePosition(progress(120, 3000), undefined, 900)).toBe(900)
    expect(resumePosition(progress(1200, 3000), undefined, 900)).toBe(1200)
    expect(resumePosition(undefined, undefined, 10)).toBeUndefined()
  })
})

describe('matchSource', () => {
  it('finds the same file, else the same provider and resolution', () => {
    const list = [src('a', { provider: 'Q' }), src('b'), src('c', { unsupported: 'No' } as Partial<Source>)]
    expect(matchSource(src('b'), list)?.id).toBe('b')
    expect(matchSource(src('zzz'), list)?.id).toBe('b')
    expect(matchSource(src('zzz', { resolution: '480p' }), list)).toBeUndefined()
  })
})

describe('nextEpisode', () => {
  const today = '2025-06-01'
  it('goes to the next aired episode, then the next season', () => {
    expect(nextEpisode({ season: 1, episode: 1 }, [ep(1), ep(2)], undefined, today)?.number).toBe(2)
    expect(nextEpisode({ season: 1, episode: 2 }, [ep(1), ep(2)], [ep(1), ep(2)], today)?.number).toBe(1)
  })
  it('stops at what has not aired', () => {
    expect(nextEpisode({ season: 1, episode: 1 }, [ep(1), ep(2, '2030-01-01')], undefined, today)).toBeUndefined()
    expect(nextEpisode({ season: 1, episode: 2 }, [ep(1), ep(2)], undefined, today)).toBeUndefined()
  })
})

describe('nextSource', () => {
  it('honors the mobile limit on initial selection and retries without changing the manual list', () => {
    const list = [src('hd'), src('blocked', { resolution: '480p', unsupported: 'No' }), src('sd', { resolution: '480p' })]
    const options = { maxHeight: 480, playableOnly: true }
    expect(nextSource(list, undefined, new Set(), options)?.id).toBe('sd')
    expect(nextSource(list, list[2], new Set(['sd']), options)).toBeUndefined()
    expect(nextSource(list, list[0], new Set(['hd']), { ...options, below: 1080 })?.id).toBe('sd')
    expect(list.map((s) => s.id)).toEqual(['hd', 'blocked', 'sd'])
  })

  it('walks the list once, skipping tried and unsupported sources', () => {
    const list = [src('a'), src('b'), src('c', { unsupported: 'No' } as Partial<Source>), src('d')]
    expect(nextSource(list, list[0], new Set(['a']))?.id).toBe('b')
    expect(nextSource(list, list[1], new Set(['a', 'b']))?.id).toBe('d')
    expect(nextSource(list, list[3], new Set(['a', 'b', 'd']))?.id).toBe('c')
    expect(nextSource(list, list[3], new Set(['a', 'b', 'c', 'd']))).toBeUndefined()
  })

  it('can refuse unsupported sources outright, as fail-over does', () => {
    const list = [src('a'), src('b', { unsupported: 'No' } as Partial<Source>), src('c', { unsupported: 'No' } as Partial<Source>)]
    expect(nextSource(list, list[0], new Set(['a']))?.id).toBe('b')
    expect(nextSource(list, list[0], new Set(['a']), { playableOnly: true })).toBeUndefined()
  })

  it('can start from the best source left and prefer a known-good audio track', () => {
    const list = [src('a'), src('b', { unsupported: 'TrueHD' } as Partial<Source>), src('c'), src('d', { audio: ['AAC'] })]
    // Not "after the current one": c is ranked above d, but d is known to have playable sound.
    expect(nextSource(list, list[2], new Set(['a', 'c']), { best: true, playableOnly: true })?.id).toBe('d')
    expect(nextSource(list, list[3], new Set(['a', 'd']), { best: true, playableOnly: true })?.id).toBe('c')
    expect(nextSource(list, list[0], new Set(['a']), { best: true, playableOnly: true, prefer: (x) => x.id === 'd' })?.id).toBe('d')
    expect(nextSource(list, list[0], new Set(['a']), { best: true, playableOnly: true })?.id).toBe('c')
  })
})

describe('nextSource below a resolution', () => {
  const list = [src('4k', { resolution: '2160p' }), src('hdr4k', { resolution: '2160p' }), src('qhd', { resolution: '1440p' }), src('fhd'), src('hd', { resolution: '720p' }), src('blank', { resolution: undefined }), src('dead', { resolution: '1080p', unsupported: 'No' } as Partial<Source>)]

  it('finds the best lower-resolution source that plays, from the top of the list', () => {
    expect(nextSource(list, list[0], new Set(['4k']), { best: true, playableOnly: true, below: 2160 })?.id).toBe('qhd')
    expect(nextSource(list, list[0], new Set(['4k']), { best: true, playableOnly: true, below: 1440 })?.id).toBe('fhd')
    expect(nextSource(list, list[0], new Set(['4k', 'qhd', 'fhd']), { best: true, playableOnly: true, below: 2160 })?.id).toBe('hd')
  })

  it('offers nothing that is not lower, nor anything that says nothing about its size', () => {
    expect(nextSource(list, list[4], new Set(['hd']), { best: true, playableOnly: true, below: 720 })).toBeUndefined()
    expect(nextSource([list[0]!, list[5]!], list[0], new Set(['4k']), { best: true, below: 2160 })).toBeUndefined()
    // Even when unsupported ones are allowed, they have to be lower.
    expect(nextSource([list[0]!, list[6]!], list[0], new Set(['4k']), { best: true, below: 1080 })).toBeUndefined()
  })

  it('reads a resolution as a height', () => {
    expect(resolutionHeight('2160p')).toBe(2160)
    expect(resolutionHeight('SD')).toBe(480)
    expect(resolutionHeight(undefined)).toBeUndefined()
  })
})

describe('remembered tracks', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('forgets every show’s picks and leaves films alone', () => {
    const data = new Map<string, string>()
    vi.stubGlobal('localStorage', { getItem: (k: string) => data.get(k) ?? null, setItem: (k: string, v: string) => void data.set(k, v) })
    titleChoices.set('show:1', { audio: 'ja', subtitle: 'en' })
    titleChoices.set('show:2', { subtitle: null })
    titleChoices.set('movie:3', { audio: 'fr' })
    expect(titleChoices.showCount()).toBe(2)
    titleChoices.forgetShows()
    expect(titleChoices.showCount()).toBe(0)
    expect(titleChoices.get('show:1')).toBeUndefined()
    expect(titleChoices.get('movie:3')).toMatchObject({ audio: 'fr' })
  })
})

describe('reusableSource', () => {
  const last = { source: src('shared'), episode: { season: 1, episode: 2 }, at: 0 }
  it('requires the exact episode even for an explicit repeated source ID', () => {
    expect(reusableSource(last, { season: 1, episode: 3 }, 'shared')).toBeUndefined()
    expect(reusableSource(last, { season: 2, episode: 2 }, 'shared')).toBeUndefined()
    expect(reusableSource(last, undefined, 'shared')).toBeUndefined()
    expect(reusableSource(last, last.episode, 'different')).toBeUndefined()
    expect(reusableSource(last, last.episode, 'shared')).toBe(last.source)
    expect(reusableSource({ source: last.source, at: 0 })).toBe(last.source)
  })
})
