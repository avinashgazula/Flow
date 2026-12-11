import { describe, expect, it } from 'vitest'
import type { ProviderState, Source } from '../../lib/sources'
import { buildICS } from '../../lib/ics'
import { icsEvent } from '../library/calendar'
import { isPlaceholderName, aboutRows, airedRefs, airsLine, nextEpisodeEntry, relatedRows, bestSource, cardOf, playsFirst, episodePrint, isNew, metaLine, heroFactsLine, ratingColumns, playFacts, playLabel, realSeasons, runtimeText, sourcesSummary, starsOf, statusLabel, titlePrint, progressPrint, todayOf, versionParts } from './logic'
import { targetSeasonNumbers } from './shows'
import { toFacts } from '../../components/printLayout'
import type { PrintPart } from '../../components/printLayout'

/** Print as the screen reads it: white facts as text, the time left as { key }. */
const plain = (parts: PrintPart[]) => toFacts(parts).map((f) => (f.key ? { key: f.text } : f.text))

const now = new Date(2026, 9, 22, 21, 30).getTime()
const source = (over: Partial<Source> = {}): Source => ({ id: 'a', origin: 'addon', provider: 'AIOStreams', title: 'x', url: 'https://x', engine: 'native', ...over })
const film = { type: 'movie' as const, year: 2024, runtime: 167, seasons: [] }

describe('how this plays', () => {
  it('prints the best version as the release says it', () => {
    const s = source({ resolution: '2160p', hdr: ['DV', 'HDR10'], audio: ['TrueHD'], audioChannels: '7.1', sizeBytes: 18.2 * 1024 ** 3 })
    expect(versionParts(s)).toEqual(['2160p', 'Dolby Vision', 'TrueHD 7.1', '18.20 GB'])
    expect(versionParts(source({ resolution: '480p' }))).toEqual(['SD'])
    expect(versionParts(source())).toEqual([])
  })

  it('says how it plays and what is compromised', () => {
    expect(playFacts(source())).toEqual({ direct: true, mode: 'Direct', notes: [] })
    const facts = playFacts(source({ engine: 'remux', convertsAudio: true, mayStutter: true }))
    expect(facts.direct).toBe(false)
    expect(facts.notes).toEqual([
      { text: 'Audio converted for this browser', tone: 'plain' },
      { text: 'May stutter on this device', tone: 'warn' },
    ])
  })

  it('offers the last played source, else the first that plays', () => {
    const list = [source({ id: 'dts', unsupported: 'DTS' }), source({ id: 'ok' }), source({ id: 'other' })]
    expect(bestSource(list)?.id).toBe('ok')
    expect(bestSource(list, list[2])?.id).toBe('other')
    expect(bestSource([list[0]!])).toBeUndefined()
  })

  it('says what Play opens: what the player remembered, else the picker\'s, else the ranking, and which of them it is', () => {
    const list = [source({ id: 'dts', unsupported: 'DTS' }), source({ id: 'ok', resolution: '1080p' }), source({ id: 'uhd', resolution: '2160p' })]
    expect(playsFirst(list)).toEqual({ source: list[1], lastPlayed: false })
    // The player plays what it remembered, so the label shows that, even when the ranking prefers another.
    expect(playsFirst(list, { source: list[2]!, matched: list[2] })).toEqual({ source: list[2], lastPlayed: true })
    // Not in this search any more: the player still opens it as remembered, so the label does too.
    const gone = source({ id: 'gone', resolution: '2160p' })
    expect(playsFirst(list, { source: gone })).toEqual({ source: gone, lastPlayed: true })
    expect(playsFirst(list, undefined, list[2])).toEqual({ source: list[2], lastPlayed: true })
  })

  it('lists who answered', () => {
    const providers: ProviderState[] = [
      { id: '1', name: 'AIOStreams', kind: 'addon', state: 'done', count: 4, torrents: 0 },
      { id: '2', name: 'Empty', kind: 'addon', state: 'done', count: 0, torrents: 0 },
      { id: '3', name: 'Trellis', kind: 'addon', state: 'done', count: 1, torrents: 0 },
      { id: '4', name: 'Down', kind: 'addon', state: 'failed', error: 'x' },
    ]
    expect(sourcesSummary(5, providers)).toBe('5 · AIOStreams, Trellis')
  })
})

describe('printed line and buttons', () => {
  it('prints a film not started with when it would end', () => {
    expect(plain(titlePrint(film, undefined, now, 'en-GB'))).toEqual(['2024', '2 h 47', 'Ends 00:17'])
  })

  it('says WATCHED first on a title watched through, with no end time to wait for', () => {
    expect(plain(titlePrint(film, undefined, now, 'en-GB', true))).toEqual(['Watched', '2024', '2 h 47'])
    // Watching it again is a resume: the time left takes over.
    expect(plain(titlePrint(film, { position: 3720, duration: 10020 }, now, 'en-GB', true))).toEqual(['2024', '2 h 47', { key: '1h45 left' }, 'Ends 23:15'])
  })

  it('puts time left in the key slot once started', () => {
    expect(plain(titlePrint(film, { position: 3720, duration: 10020 }, now, 'en-GB'))).toEqual(['2024', '2 h 47', { key: '1h45 left' }, 'Ends 23:15'])
    // Under the hero's progress bar a film adds only what the facts line above doesn't say.
    expect(plain(progressPrint(film, { position: 3720, duration: 10020 }, now, 'en-GB'))).toEqual([{ key: '1h45 left' }, 'Ends 23:15'])
  })

  it('prints a series by its seasons, and a started one by its episode', () => {
    const show = { type: 'show' as const, year: 2008, runtime: 47, seasons: [{ number: 0, name: 'Specials', episodeCount: 1 }, { number: 1, name: 'Season 1', episodeCount: 7 }] }
    expect(plain(titlePrint(show, undefined, now, 'en-GB'))).toEqual(['2008', '1 season', '47 min', 'Ends 22:17'])
    expect(plain(titlePrint(show, { position: 600, duration: 2700, episode: { season: 3, episode: 7 } }, now, 'en-GB'))).toEqual(['S3 E7', { key: '35m left' }, 'Ends 22:05'])
  })

  it('ranks the year lowest, so a narrow line drops it first and keeps the time left and the end time', () => {
    const facts = toFacts(titlePrint(film, { position: 3720, duration: 10020 }, now, 'en-GB'))
    const order = [...facts].sort((a, b) => a.rank - b.rank).map((f) => f.text)
    expect(order[0]).toBe('1h45 left')
    expect(order[1]).toBe('Ends 23:15')
    expect(order.at(-1)).toBe('2024')
  })

  it('knows an episode named only by its number', () => {
    expect(isPlaceholderName('Episode 7', 7)).toBe(true)
    expect(isPlaceholderName(' episode 7 ', 7)).toBe(true)
    expect(isPlaceholderName('', 7)).toBe(true)
    expect(isPlaceholderName('The Reckoning', 7)).toBe(false)
    expect(isPlaceholderName('Episode 8', 7)).toBe(false)
  })

  it('labels the Play button', () => {
    expect(playLabel(film, { position: 3720, duration: 10020 }, undefined, now, 'en-GB')).toEqual({ text: 'Resume', spoken: 'Resume, 1 h 45 min left' })
    expect(playLabel({ type: 'show', runtime: 47 }, { position: 600, duration: 2700, episode: { season: 3, episode: 7 } }, undefined, now, 'en-GB')).toEqual({ text: 'Resume S3 E7', spoken: 'Resume S3 E7, 35 min left' })
    expect(playLabel(film, undefined, undefined, now, 'en-GB').text).toBe('Play · ends 00:17')
    expect(playLabel({ type: 'show', runtime: 47 }, undefined, { season: 1, episode: 1 }, now, 'en-GB').text).toBe('Play S1 E1 · ends 22:17')
  })

  it('builds the meta line from what is known', () => {
    expect(metaLine({ type: 'movie', year: 2024, runtime: 167, certification: 'PG-13', genreNames: ['Science Fiction', 'Adventure', 'Drama'] }, [])).toBe('2024 · 2 h 47 min · PG-13 · Science Fiction, Adventure')
    expect(metaLine({ type: 'show', year: 2008, runtime: 47, genreNames: [] }, ['Drama'])).toBe('2008 · 47 min per episode · Drama')
  })
})

describe('the facts over a title page', () => {
  it('reads as the apps do: the year, two genres and the length, with the certification apart for its badge', () => {
    expect(heroFactsLine({ type: 'movie', year: 2024, runtime: 167, certification: 'PG-13', genreNames: ['Science Fiction', 'Adventure', 'Drama'], seasons: [] }, [])).toEqual({ certification: 'PG-13', parts: ['2024', 'Science Fiction, Adventure', '2h47'] })
  })

  it('counts a series in seasons, leaving out specials', () => {
    const seasons = [{ number: 0, name: 'Specials', episodeCount: 2 }, { number: 1, name: 'S1', episodeCount: 7 }]
    expect(heroFactsLine({ type: 'show', year: 2008, runtime: 47, certification: 'TV-MA', genreNames: ['Drama', 'Crime'], seasons }, [])).toEqual({ certification: 'TV-MA', parts: ['2008', 'Drama, Crime', '1 season'] })
  })

  it('has no badge, and no gaps, for what it does not know', () => {
    expect(heroFactsLine({ type: 'show', year: 2008, runtime: 0, certification: undefined, genreNames: [], seasons: [] }, ['Drama'])).toEqual({ certification: undefined, parts: ['2008', 'Drama'] })
  })

  it('shares ratings over even columns, never one alone on a line', () => {
    expect([ratingColumns(7, 4), ratingColumns(6, 4), ratingColumns(4, 4), ratingColumns(3, 4), ratingColumns(7, 6), ratingColumns(0, 4)]).toEqual([4, 3, 4, 3, 4, 1])
  })
})

describe('episodes', () => {
  it('marks an episode new for two weeks, and only when it has aired', () => {
    expect(isNew('2026-10-15', now)).toBe(true)
    expect(isNew('2026-09-01', now)).toBe(false)
    expect(isNew('2026-11-01', now)).toBe(false)
    expect(isNew(undefined, now)).toBe(false)
  })

  it('prints runtime, with NEW first, and says when one has not aired', () => {
    expect(plain(episodePrint({ runtime: 47, airDate: '2026-10-15' }, { aired: true, watched: false, now }))).toEqual(['New', '47 min'])
    expect(plain(episodePrint({ runtime: 47, airDate: '2026-10-15' }, { aired: true, watched: true, now }))).toEqual(['47 min'])
    expect(plain(episodePrint({ runtime: 47, airDate: '2027-01-01' }, { aired: false, watched: false, now }))).toEqual(['Not yet aired'])
    expect(plain(episodePrint({}, { aired: true, watched: false, now }))).toEqual([])
  })
})

describe('about', () => {
  const dune = {
    type: 'movie' as const,
    date: '2024-02-27',
    runtime: 167,
    seasons: [],
    crew: [{ id: 1, name: 'Denis Villeneuve', role: 'Director' }, { id: 2, name: 'Hans Zimmer', role: 'Original Music Composer' }],
    certification: 'PG-13',
    status: 'Released',
    originalLanguage: 'en',
    originCountries: ['US', 'CA'],
    budget: 190_000_000,
    revenue: 714_444_358,
    productionCompanies: ['Legendary Pictures', 'Warner Bros. Pictures'],
    networks: [],
  }

  it('always lists the essentials, in the apps’ order', () => {
    expect(aboutRows(dune, { full: false, locale: 'en-GB' })).toEqual([
      { label: 'Released', value: '27 Feb 2024' },
      { label: 'Runtime', value: '2 h 47 min' },
      { label: 'Director', value: 'Denis Villeneuve' },
      { label: 'Rated', value: 'PG-13' },
    ])
  })

  it('adds status, language, countries, money and companies when About is on', () => {
    const rows = aboutRows(dune, { full: true, locale: 'en-GB' })
    expect(rows.slice(4)).toEqual([
      { label: 'Status', value: 'Released' },
      { label: 'Original Language', value: 'English' },
      { label: 'Countries', value: 'United States, Canada' },
      { label: 'Budget', value: '$190M' },
      { label: 'Revenue', value: '$714.4M' },
      { label: 'Production', value: 'Legendary Pictures, Warner Bros. Pictures', wide: true },
    ])
  })

  it('names a series by its creators, seasons and network, and leaves out what TMDB does not have', () => {
    const show = { ...dune, type: 'show' as const, status: 'Returning Series', runtime: 47, budget: undefined, revenue: undefined, productionCompanies: [], originCountries: ['US'], networks: ['HBO'], seasons: [{ number: 0, name: 'Specials', episodeCount: 2 }, { number: 1, name: 'S1', episodeCount: 8 }], crew: [{ id: 3, name: 'Vince Gilligan', role: 'Creator' }] }
    const rows = aboutRows(show, { full: true, locale: 'en-GB' })
    expect(rows.map((r) => `${r.label}: ${r.value}`)).toEqual(['First Aired: 27 Feb 2024', 'Runtime: 47 min', 'Seasons: 1', 'Created By: Vince Gilligan', 'Rated: PG-13', 'Status: Returning', 'Original Language: English', 'Country: United States', 'Network: HBO'])
  })

  it('prints runtimes and statuses the way the apps do', () => {
    expect(runtimeText(60)).toBe('1 h')
    expect(runtimeText(45)).toBe('45 min')
    expect(statusLabel('Returning Series')).toBe('Returning')
    expect(statusLabel('Ended')).toBe('Ended')
  })
})

describe('series helpers', () => {
  it('lists Specials last, and not at all when they are turned off', () => {
    const seasons = [{ number: 0 }, { number: 2 }, { number: 1 }]
    expect(realSeasons(seasons).map((x) => x.number)).toEqual([1, 2, 0])
    expect(realSeasons(seasons, false).map((x) => x.number)).toEqual([1, 2])
  })

  it('counts an episode as aired only when it has a date that is today or earlier', () => {
    const today = todayOf(Date.UTC(2026, 9, 24, 12))
    expect(today).toBe('2026-10-24')
    expect(airedRefs([{ season: 1, number: 1, airDate: '2026-10-24' }, { season: 1, number: 2, airDate: '2026-10-25' }, { season: 1, number: 3 }], today)).toEqual([{ season: 1, episode: 1 }])
  })

  it('keeps a library entry small', () => {
    const entry = cardOf({ type: 'show', id: 1, title: 'A', overview: 'x', genres: [1], poster: '/p', cast: [1, 2, 3] } as never)
    expect(Object.keys(entry)).not.toContain('cast')
    expect(entry.poster).toBe('/p')
  })

  it('turns a 1 to 10 score into whole stars, two points each', () => {
    expect([undefined, 1, 2, 7, 10].map(starsOf)).toEqual([0, 0, 1, 3, 5])
  })
})

describe('next episode line', () => {
  const now = new Date(2026, 10, 9, 12).getTime()
  it('says the day it airs, in the viewer’s own day', () => {
    expect(airsLine({ season: 2, number: 5, airDate: '2026-11-09' }, now, 'en-US')).toEqual({ text: 'S2 E5 airs today', spoken: 'Season 2 episode 5 airs today' })
    expect(airsLine({ season: 2, number: 5, airDate: '2026-11-10' }, now, 'en-US')?.text).toBe('S2 E5 airs tomorrow')
    expect(airsLine({ season: 2, number: 5, airDate: '2026-11-14' }, now, 'en-US')?.text).toBe('S2 E5 airs Sat, Nov 14')
    expect(airsLine({ season: 2, number: 5, airDate: '2027-01-08' }, now, 'en-US')?.text).toContain('2027')
  })
  it('says nothing without a day', () => {
    expect(airsLine(undefined, now)).toBeUndefined()
    expect(airsLine({ season: 1, number: 1 }, now)).toBeUndefined()
  })
  it('makes the same one-day calendar event Upcoming makes', () => {
    const entry = nextEpisodeEntry({ type: 'show', id: 1396, title: 'Breaking Bad', overview: 'x', genres: [], nextEpisode: { id: 1, season: 2, number: 5, name: 'Gray Matter', overview: 'Walt.', airDate: '2026-11-14' } })
    expect(entry).toMatchObject({ id: 'show:1396:s2e5', iso: '2026-11-14' })
    const event = icsEvent(entry!)
    expect(event).toMatchObject({ uid: 'show-1396-s2e5@flow-web', title: 'Breaking Bad — S2E5 · Gray Matter', day: '2026-11-14', description: 'Walt.' })
    expect(buildICS([event], now)).toContain('DTSTART;VALUE=DATE:20261114')
  })
  it('has no event for a day it does not know', () => {
    expect(nextEpisodeEntry({ type: 'show', id: 1, title: 'A', overview: '', genres: [], nextEpisode: { id: 1, season: 1, number: 1, name: '', overview: '' } })).toBeUndefined()
  })
})

describe('More Like This and Similar', () => {
  const list = (n: number) => Array.from({ length: n }, (_, i) => ({ type: 'movie' as const, id: i, title: '', overview: '', genres: [] }))
  it('shows Similar only when fewer than six are recommended', () => {
    expect(relatedRows({ recommendations: list(5), similar: list(4) })).toEqual({ recommendations: true, similar: true })
    expect(relatedRows({ recommendations: list(6), similar: list(4) })).toEqual({ recommendations: true, similar: false })
    expect(relatedRows({ recommendations: list(0), similar: list(4) })).toEqual({ recommendations: false, similar: true })
    expect(relatedRows({ recommendations: list(2), similar: [] }).similar).toBe(false)
  })
})

describe('targetSeasonNumbers', () => {
  const seasons = [{ number: 0 }, { number: 1 }, { number: 2 }, { number: 3 }, { number: 4 }]
  it('picks only the first regular season when nothing has been watched', () => {
    expect(targetSeasonNumbers(seasons, [])).toEqual([1])
  })
  it('picks the furthest watched season and the next regular season', () => {
    expect(targetSeasonNumbers(seasons, [{ season: 2, episode: 4 }])).toEqual([2, 3])
    expect(targetSeasonNumbers(seasons, [{ season: 4, episode: 1 }])).toEqual([4])
    expect(targetSeasonNumbers(seasons, [{ season: 99, episode: 1 }])).toEqual([1])
  })
})
