import { describe, expect, it } from 'vitest'
import type { Progress } from '../../lib/store/library'
import type { MediaItem } from '../../lib/tmdb/types'
import { episodeLine, episodeShort, firstWithStill, formatPrint, heroFacts, formatSpoken, inProgress, isLeftBehind, pickCaption, pickMeta, pickPrint, resumePrint, startedPrint, secondsLeft, spokenPick, spokenResume, watchedFraction } from './logic'
import { toFacts } from '../../components/printLayout'
import type { PrintPart } from '../../components/printLayout'

/** Print as the screen reads it: white facts as text, the time left as { key }. */
const plain = (parts: PrintPart[]) => toFacts(parts).map((f) => (f.key ? { key: f.text } : f.text))

const item = (over: Partial<MediaItem> = {}): MediaItem => ({ type: 'movie', id: 1, title: 'Dune: Part Two', overview: '', genres: [878, 12], year: 2024, rating: 8.24, ...over })
const entry = (key: string, updatedAt: number, over: Partial<Progress> = {}): Progress => ({ key, item: item(), position: 1750, duration: 2820, updatedAt, ...over })
const now = new Date(2026, 9, 22, 21, 30).getTime()
const nbsp = ' '

describe('Up Next', () => {
  it('orders in-progress titles by most recent, and drops ones with no length', () => {
    const list = inProgress({ a: entry('a', 10), b: entry('b', 30), c: entry('c', 20), d: entry('d', 40, { duration: 0 }) })
    expect(list.map((p) => p.key)).toEqual(['b', 'c', 'a'])
  })

  it('lets go of a place once its title is watched, and keeps a second viewing', () => {
    const min = 60_000
    const show = (updatedAt: number) => entry('show:7', updatedAt, { item: item({ type: 'show', id: 7 }), episode: { season: 1, episode: 3 } })
    expect(isLeftBehind(show(50 * min), { 'show:7:s1e3': 100 * min }, [])).toBe(true)
    expect(isLeftBehind(show(50 * min), { 'show:7:s2e1': 100 * min }, [])).toBe(true)
    expect(isLeftBehind(show(105 * min), { 'show:7:s1e3': 100 * min }, [])).toBe(true)
    expect(isLeftBehind(show(50 * min), { 'show:7:s1e2': 100 * min, 'show:70:s1e3': 100 * min, 'show:7:s0e9': 100 * min }, [])).toBe(false)
    expect(isLeftBehind(show(200 * min), { 'show:7:s1e3': 100 * min }, [])).toBe(false)
    const film = entry('movie:1', 50 * min)
    expect(isLeftBehind(film, {}, [{ key: 'movie:1', watchedAt: 60 * min }])).toBe(true)
    expect(isLeftBehind(film, {}, [{ key: 'movie:1', watchedAt: 10 * min }, { key: 'movie:2', watchedAt: 60 * min }])).toBe(false)
  })

  it('counts what is left, never below zero, and how far through', () => {
    expect(secondsLeft({ position: 1750, duration: 2820 })).toBe(1070)
    expect(secondsLeft({ position: 3000, duration: 2820 })).toBe(0)
    expect(watchedFraction({ position: 705, duration: 2820 })).toBeCloseTo(0.25)
    expect(watchedFraction({ position: 9000, duration: 2820 })).toBe(1)
  })

  it('names an episode, and nothing for a film', () => {
    expect(episodeLine({ season: 3, episode: 7, name: 'Fly' })).toBe('S3 E7 · Fly')
    expect(episodeLine({ season: 3, episode: 7 })).toBe('S3 E7')
    expect(episodeShort({ season: 3, episode: 7, name: 'Fly' })).toBe('S3 E7')
    expect(episodeLine()).toBeUndefined()
  })
})

describe('edge print for something started', () => {
  it('reads episode, time left as the key fact, end time, then format', () => {
    const p = entry('a', 1, { item: item({ type: 'show' }), episode: { season: 3, episode: 7 }, position: 1740, duration: 2820 })
    expect(plain(resumePrint(p, now, { resolution: '2160p', hdr: ['DV'], quality: 'REMUX' }, 'en-GB'))).toEqual(['S3 E7', { key: '18m left' }, 'Ends 21:48', '2160p', 'DV', 'REMUX'])
  })

  it('leaves out what is not known: no episode for a film, no format before one has played', () => {
    expect(plain(resumePrint(entry('b', 1, { position: 0, duration: 2 * 3600 }), now, undefined, 'en-GB'))).toEqual([{ key: '2h left' }, 'Ends 23:30'])
  })

  it('prints the picture, then the sound when the release names it', () => {
    expect(formatPrint({ resolution: '2160p', hdr: ['DV', 'HDR10'], quality: 'WEB-DL', audio: ['TrueHD'], audioChannels: '7.1' })).toEqual(['2160p', 'DV', 'TrueHD 7.1'])
  })

  it('lists the format of the last source as print, and as words', () => {
    expect(formatPrint({ resolution: '1080p', quality: 'WEB-DL' })).toEqual(['1080p', 'WEB-DL'])
    expect(formatPrint()).toEqual([])
    expect(formatSpoken({ resolution: '2160p', hdr: ['DV'], quality: 'REMUX' })).toBe('2160p Dolby Vision REMUX')
    expect(formatSpoken({})).toBeUndefined()
  })
})

describe('edge print for something not started', () => {
  const seasons = [
    { number: 0, name: 'Specials', episodeCount: 3 },
    { number: 1, name: 'S1', episodeCount: 10 },
    { number: 2, name: 'S2', episodeCount: 8 },
  ]
  const ep = (airDate: string) => ({ id: 1, season: 2, number: 1, name: '', overview: '', airDate })

  it('says only what the list knew until the detail arrives', () => {
    expect(plain(pickPrint(item(), undefined, now))).toEqual(['Film', '8.2'])
    expect(plain(pickPrint(item({ type: 'show' }), undefined, now))).toEqual(['Series', '8.2'])
  })

  it('gives a film its runtime and rating, and when it would end where there is room', () => {
    expect(plain(pickPrint(item(), { runtime: 167, seasons: [] }, now))).toEqual(['2h47', '8.2'])
    expect(plain(pickPrint(item(), { runtime: 167, seasons: [] }, now, { ends: true, locale: 'en-GB' }))).toEqual(['2h47', 'Ends 00:17', '8.2'])
  })

  it('prints NEW EP in the same ink as the rest', () => {
    const facts = toFacts(pickPrint(item({ type: 'show' }), { seasons, lastEpisode: ep('2026-10-15') }, now))
    expect(facts[0]).toMatchObject({ text: 'New ep', rank: 0 })
    expect(facts.some((f) => f.key)).toBe(false)
  })

  it('gives a series its seasons, or NEW EP when one aired in the last two weeks', () => {
    expect(plain(pickPrint(item({ type: 'show' }), { seasons }, now))).toEqual(['2 seasons', '8.2'])
    expect(plain(pickPrint(item({ type: 'show' }), { seasons: seasons.slice(0, 2) }, now))).toEqual(['1 season', '8.2'])
    expect(plain(pickPrint(item({ type: 'show' }), { seasons, lastEpisode: ep('2026-10-15') }, now))).toEqual(['New ep', '8.2'])
    expect(plain(pickPrint(item({ type: 'show' }), { seasons, lastEpisode: ep('2026-09-01') }, now))).toEqual(['2 seasons', '8.2'])
  })
})

describe('the line under a card\u2019s title', () => {
  it('says where you are and how long is left for something started, as the lead does', () => {
    expect(plain(startedPrint(entry('show:1', 0, { episode: { season: 3, episode: 7, name: 'One Minute' } })))).toEqual(['S3 E7', { key: '18m left' }])
    expect(plain(startedPrint(entry('movie:1', 0, { position: 0, duration: 6240 })))).toEqual([{ key: '1h44 left' }])
  })

  it('says New episode for a series with one in the last two weeks, and nothing else about a title not started', () => {
    const detail = (airDate: string) => ({ runtime: 50, seasons: [{ number: 1, name: 'S1', episodeCount: 8 }], lastEpisode: { id: 1, season: 1, number: 8, name: '', overview: '', airDate } })
    expect(plain(pickCaption({ type: 'show' }, detail('2026-10-20'), now))).toEqual(['New episode'])
    expect(pickCaption({ type: 'show' }, detail('2026-09-01'), now)).toEqual([])
    expect(pickCaption({ type: 'show' }, undefined, now)).toEqual([])
    // Once that episode is watched it isn't new to you; an earlier one watched changes nothing.
    expect(pickCaption({ type: 'show' }, detail('2026-10-20'), now, [{ season: 1, episode: 8 }])).toEqual([])
    expect(plain(pickCaption({ type: 'show' }, detail('2026-10-20'), now, [{ season: 1, episode: 7 }]))).toEqual(['New episode'])
    expect(pickCaption({ type: 'movie' }, undefined, now)).toEqual([])
  })
})

describe('words for titles and screen readers', () => {
  it('gives a title its plain facts', () => {
    expect(pickMeta(item())).toBe('Film · 2024 · Science Fiction, Adventure')
    expect(pickMeta(item({ type: 'show', genres: [18], year: undefined }))).toBe('Series · Drama')
    // A card whose strip already says Film leaves it out of the line under the title.
    expect(pickMeta(item(), { kind: false })).toBe('2024 · Science Fiction, Adventure')
  })

  it('reads a started title naturally, with the end time in the locale and the format', () => {
    const p = entry('a', 1, { item: item({ title: 'Breaking Bad', type: 'show' }), episode: { season: 3, episode: 7 }, position: 1740, duration: 2820 })
    expect(spokenResume(p, now, 'en-US', { resolution: '2160p', hdr: ['DV'] })).toBe(`Breaking Bad, season 3 episode 7, 18 minutes left, ends 9:48${nbsp}PM, 2160p Dolby Vision`)
    expect(spokenResume(entry('b', 1, { position: 0, duration: 2 * 3600 }), now, 'en-GB')).toBe('Dune: Part Two, 2 hours left, ends 23:30')
  })

  it('reads a title not started, with its runtime when known', () => {
    expect(spokenPick(item())).toBe('Dune: Part Two, film, 2024, rated 8.2 on TMDB')
    expect(spokenPick(item(), { runtime: 167, seasons: [] })).toBe('Dune: Part Two, film, 2024, 2 hours 47 minutes, rated 8.2 on TMDB')
    expect(spokenPick(item({ rating: undefined, type: 'show' }))).toBe('Dune: Part Two, series, 2024')
  })

  it('finds the first title with a still', () => {
    expect(firstWithStill([item({ id: 1 }), item({ id: 2, backdrop: '/a.jpg' })])?.id).toBe(2)
    expect(firstWithStill(undefined)).toBeUndefined()
  })
})

describe('the lead\u2019s line of facts', () => {
  it('says where you are and how long is left for something started', () => {
    const episode = { position: 1740, duration: 2820, episode: { season: 3, episode: 7 } }
    expect(heroFacts(item({ type: 'show', genres: [18, 80] }), episode)).toEqual(['S3 E7', '18m left'])
    expect(heroFacts(item({ genres: [878] }), { position: 3720, duration: 10020 })).toEqual(['2024', '1h45 left'])
  })

  it('says what a title is when it has not been started: genre, year, rating', () => {
    expect(heroFacts(item({ type: 'show', genres: [18, 80], year: 2008 }), undefined, 'TV-MA')).toEqual(['Drama', '2008', 'TV-MA'])
    expect(heroFacts(item(), undefined)).toEqual(['Science Fiction', '2024'])
  })

  it('leaves out what it does not know, so the line has no gaps', () => {
    expect(heroFacts(item({ genres: [], year: undefined }), undefined, 'PG-13')).toEqual(['PG-13'])
    expect(heroFacts(item({ genres: [], year: undefined }), undefined)).toEqual([])
  })
})
