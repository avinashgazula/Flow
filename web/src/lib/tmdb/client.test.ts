import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { settingsStore } from '../store/settings'
import { api, item, looksAhead } from './client'
import { trailers } from './detail'
import { bestLogo, logoLanguages } from './logo'
import { srcSet, imageURL } from './images'
import { tmdbReviews } from '../reviews'

/** Answers each TMDB path with what is given for it, and with an empty list anywhere else. */
function tmdbAnswers(answers: Record<string, unknown>) {
  settingsStore.set({ tmdbKey: 'k', region: 'US' })
  vi.stubGlobal('fetch', vi.fn(async (url: string) => new Response(JSON.stringify(answers[new URL(url).pathname.replace('/3', '')] ?? { results: [] }))))
}
beforeEach(() => tmdbAnswers({}))
afterEach(() => {
  vi.unstubAllGlobals()
  settingsStore.set({ tmdbKey: '', showUnreleasedTitles: undefined })
})

describe('TMDB normalising', () => {
  it('reads a film from a trending result', () => {
    const m = item({ id: 693134, media_type: 'movie', title: 'Dune: Part Two', release_date: '2024-02-27', vote_average: 8.234, genre_ids: [878, 12], poster_path: '/p.jpg', overview: 'x' })
    expect(m).toMatchObject({ type: 'movie', id: 693134, title: 'Dune: Part Two', year: 2024, rating: 8.2, genres: [878, 12], poster: '/p.jpg' })
  })

  it('reads a show and leaves out people', () => {
    expect(item({ id: 1396, media_type: 'tv', name: 'Breaking Bad', first_air_date: '2008-01-20' })).toMatchObject({ type: 'show', year: 2008, title: 'Breaking Bad' })
    expect(item({ id: 17419, media_type: 'person', name: 'Bryan Cranston' })).toBeUndefined()
  })

  it('takes the list’s type when the result has none', () => {
    expect(item({ id: 1, name: 'A Show' }, 'show')?.type).toBe('show')
    expect(item({ id: 2, title: 'A Film' })?.type).toBe('movie')
  })

  it('treats a missing date as no year', () => {
    expect(item({ id: 3, title: 'Untitled', release_date: '' })?.year).toBeUndefined()
  })
})

describe('Images', () => {
  it('offers every poster width and passes full URLs through', () => {
    expect(srcSet('/a.jpg', 'poster')).toContain('https://image.tmdb.org/t/p/w342/a.jpg 342w')
    expect(srcSet('/a.jpg', 'backdrop')).toContain('original/a.jpg 3840w')
    expect(imageURL('https://example.com/x.png', 300)).toBe('https://example.com/x.png')
    expect(imageURL(undefined, 300)).toBeUndefined()
  })
})

describe('A title page’s details', () => {
  const video = (name: string, type: string, official = true, site = 'YouTube') => ({ key: name, name, site, type, official })
  const shop = (id: number, name: string, order: number) => ({ provider_id: id, provider_name: name, logo_path: `/${id}.png`, display_priority: order })
  const film = {
    id: 7, title: 'A Film', release_date: '2024-02-27', budget: 190_000_000, revenue: 714_444_358, genres: [], runtime: 120,
    production_countries: [{ iso_3166_1: 'US' }], origin_country: ['US'], production_companies: [{ name: 'One Studio' }, { name: 'Two Studio' }],
    images: { logos: [{ file_path: '/logo.png', iso_639_1: 'en', vote_average: 5 }] },
    videos: { results: [video('Behind the Scenes', 'Behind the Scenes'), video('Teaser', 'Teaser'), video('Elsewhere', 'Trailer', true, 'Vimeo'), video('Trailer', 'Trailer')] },
    'watch/providers': { results: { US: { flatrate: [shop(1, 'Stream', 1)], rent: [shop(3, 'Second Shop', 2), shop(2, 'First Shop', 1)], buy: [shop(2, 'First Shop', 1)] } } },
  }

  it('reads about facts, trailers, services and logo art', async () => {
    tmdbAnswers({ '/movie/7': film })
    const d = await api.detail('movie', 7)
    expect(d).toMatchObject({ budget: 190_000_000, revenue: 714_444_358, originCountries: ['US'], productionCompanies: ['One Studio', 'Two Studio'], logo: '/logo.png' })
    // YouTube only, official trailers first, then teasers and the rest.
    expect(d.trailers.map((v) => v.name)).toEqual(['Trailer', 'Teaser', 'Behind the Scenes'])
    expect(d.trailer?.name).toBe('Trailer')
    // Every way to watch, in the region's own order.
    expect(d.providers.stream.map((p) => p.name)).toEqual(['Stream'])
    expect(d.providers.rent.map((p) => p.name)).toEqual(['First Shop', 'Second Shop'])
    expect(d.providers.buy.map((p) => p.name)).toEqual(['First Shop'])
  })

  it('names a director who also produced and wrote the film as its director', async () => {
    const person = (id: number, name: string, job: string) => ({ id, name, job })
    tmdbAnswers({ '/movie/7': { ...film, credits: { cast: [], crew: [person(1, 'Both', 'Producer'), person(2, 'Music', 'Original Music Composer'), person(1, 'Both', 'Writer'), person(1, 'Both', 'Director')] } } })
    expect((await api.detail('movie', 7)).crew.map((c) => [c.name, c.role])).toEqual([['Both', 'Director'], ['Music', 'Original Music Composer']])
  })

  it('cleans reviews of Markdown, entities and line breaks, and keeps spoiler tags for the page to hide', async () => {
    tmdbAnswers({ '/movie/7/reviews': { results: [
      { id: 'a', author: 'someone', author_details: { rating: 9 }, created_at: '2024-03-01T00:00:00Z', content: '**Stunning** from the first frame &amp; then some. More [on my blog](https://example.com).' },
      { id: 'b', author: 'another', author_details: {}, content: 'Patient.\r\n\r\nNot for everyone. [spoiler]It ends.[/spoiler]' },
    ] } })
    const reviews = await tmdbReviews('movie', 7)
    expect(reviews[0]).toMatchObject({ id: 'tmdb:a', source: 'tmdb', author: 'someone', rating: 9, spoiler: false })
    expect(reviews[0]!.text).toBe('Stunning from the first frame & then some. More on my blog.')
    expect(reviews[1]!.text).toContain('Patient.\n\nNot for everyone.')
    expect(reviews[1]!.text).toContain('[spoiler]')
  })

  it('shows only the viewer’s own region’s services', async () => {
    tmdbAnswers({ '/movie/7': film })
    settingsStore.set({ region: 'DE' })
    expect((await api.detail('movie', 7)).providers).toMatchObject({ stream: [], free: [], rent: [], buy: [] })
  })

  it('keeps the Specials season in the list and a show’s countries', async () => {
    const season = (n: number) => ({ id: n, season_number: n, name: n ? `Season ${n}` : 'Specials', episode_count: 7 })
    tmdbAnswers({ '/tv/8': { id: 8, name: 'A Show', first_air_date: '2008-01-20', genres: [], origin_country: ['US'], seasons: [0, 1, 2].map(season) } })
    const d = await api.detail('show', 8)
    expect(d.seasons.map((x) => x.number)).toEqual([0, 1, 2])
    expect(d.originCountries).toEqual(['US'])
    expect(d.budget).toBeUndefined()
  })

  it('ranks videos by kind and officialness and drops other sites', () => {
    const video = (key: string, type: string, official: boolean, site = 'YouTube') => ({ key, name: key, site, type, official })
    expect(trailers({ videos: { results: [video('clip', 'Clip', true), video('teaser', 'Teaser', false), video('t2', 'Trailer', false), video('t1', 'Trailer', true), video('vim', 'Trailer', true, 'Vimeo')] } }).map((v) => v.key)).toEqual(['t1', 't2', 'teaser', 'clip'])
  })
})

describe('Show Unreleased Titles', () => {
  it('treats a Discover query dated after today as looking ahead on purpose', () => {
    const now = new Date(2026, 10, 7)
    expect(looksAhead({ 'primary_release_date.gte': '2026-11-20' }, now)).toBe(true)
    expect(looksAhead({ 'first_air_date.lte': '2027-01-01' }, now)).toBe(true)
    expect(looksAhead({ 'primary_release_date.gte': '2020-01-01', 'primary_release_date.lte': '2026-11-07', sort_by: 'popularity.desc' }, now)).toBe(false)
    expect(looksAhead({ with_genres: '28' }, now)).toBe(false)
  })

  it('leaves a list alone with the setting on, and drops titles dated ahead with it off', async () => {
    const out = { id: 1, title: 'Out', release_date: '2001-01-01' }
    tmdbAnswers({ '/trending/movie/week': { page: 1, total_pages: 1, results: [out, { id: 2, title: 'Ahead', release_date: '2999-01-01' }] } })
    settingsStore.set({ showUnreleasedTitles: undefined })
    expect((await api.trending('movie')).results.map((m) => m.title)).toEqual(['Out', 'Ahead'])
    settingsStore.set({ showUnreleasedTitles: false })
    expect((await api.trending('movie')).results.map((m) => m.title)).toEqual(['Out'])
  })
})

describe('A title’s logo art', () => {
  it('prefers the viewer’s language, then English, then a logo with none', () => {
    const logos = [
      { file_path: '/none.png', iso_639_1: null, vote_average: 9 },
      { file_path: '/en.png', iso_639_1: 'en', vote_average: 5 },
      { file_path: '/fr.png', iso_639_1: 'fr', vote_average: 1 },
    ]
    expect(bestLogo(logos, 'fr-FR')).toBe('/fr.png')
    expect(bestLogo(logos, 'de-DE')).toBe('/en.png')
    expect(bestLogo([logos[0]!], 'de-DE')).toBe('/none.png')
    expect(bestLogo([], 'en-US')).toBeUndefined()
    expect(bestLogo(undefined, 'en-US')).toBeUndefined()
  })

  it('takes the best voted of the same language', () => {
    expect(bestLogo([{ file_path: '/a.png', iso_639_1: 'en', vote_average: 3 }, { file_path: '/b.png', iso_639_1: 'en', vote_average: 6 }], 'en-US')).toBe('/b.png')
  })

  it('asks for the viewer’s language, English and the language-less ones', () => {
    expect(logoLanguages('fr-FR')).toBe('fr,en,null')
    expect(logoLanguages('en-GB')).toBe('en,null')
  })

  it('is nothing for a title that has none', async () => {
    tmdbAnswers({ '/movie/7/images': { logos: [{ file_path: '/en.png', iso_639_1: 'en', vote_average: 5 }] }, '/movie/8/images': { logos: [] } })
    expect(await api.logo('movie', 7)).toBe('/en.png')
    expect(await api.logo('movie', 8)).toBeUndefined()
  })
})
