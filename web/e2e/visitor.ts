import { addonManifest, addonURL, playedBefore, playlistURL } from './services'
import { listed, recordedAt, tmdbAnswer } from './recordings'

/* Someone who has used Marquee for a while: a TMDB key, an add-on, channels, two teams, and a year of watching. It is what their
   browser would hold, written to its storage before a page opens. Titles come from TMDB's recorded answers. */

type Raw = { id: number; title?: string; name?: string; release_date?: string; first_air_date?: string; overview: string; poster_path: string; backdrop_path: string; vote_average: number; genres: { id: number }[]; runtime?: number | null }

const known = [693134, 872585, 157336, 155, 27205, 496243, 569094, 603, 438631, 475557, 299534, 13]
// The last two were showing when the recordings were made, which is what Upcoming needs.
const shows = [1396, 66732, 100088, 94997, 82856, 119051, 94605, 126308, 76331, 107113, 456]
const day = 86_400_000

/** Whole seasons seen, as how many episodes each has, then how many of the next. */
const seen: [show: number, seasons: number[], then: number][] = [
  [1396, [7, 13], 6], [100088, [9], 2], [66732, [8, 9, 8], 3], [94997, [10], 4], [119051, [8], 6], [76331, [10], 3],
]

async function build() {
  const now = Date.parse(recordedAt)
  // Something seen that is on Home's and Explore's lists as well, so they have a card to say so on.
  const popular = new Set((await listed('/movie/popular?language=en-US&page=1&region=US')).map((x) => x.id))
  const trending = (await listed('/trending/movie/week?language=en-US&page=1')).filter((x) => popular.has(x.id) && x.date < recordedAt)[0]!.id
  const films = [...known, trending]
  const raw = new Map<number, Raw>()
  await Promise.all([...films.map((id) => ['movie', id] as const), ...shows.map((id) => ['tv', id] as const)].map(async ([type, id]) => raw.set(id, await tmdbAnswer<Raw>(`/${type}/${id}?language=en-US`))))
  const item = (id: number) => {
    const t = raw.get(id)!
    const date = t.release_date ?? t.first_air_date ?? ''
    return { type: films.includes(id) ? 'movie' : 'show', id, title: t.title ?? t.name, year: Number(date.slice(0, 4)), date, overview: t.overview, poster: t.poster_path, backdrop: t.backdrop_path, rating: Math.round(t.vote_average * 10) / 10, genres: t.genres.map((g) => g.id) }
  }
  const key = (id: number) => `${films.includes(id) ? 'movie' : 'show'}:${id}`
  const entry = (id: number) => ({ key: key(id), item: item(id) })

  // An episode or two most evenings since the spring, six evenings in a row a few weeks back, and a film now and then.
  const plays: object[] = []
  const watched = (id: number, daysAgo: number, hour: number, n: number) => {
    const at = new Date(now - daysAgo * day).setUTCHours(hour, 15, 0, 0)
    const film = films.includes(id)
    plays.push({ ...entry(id), ...(film ? {} : { episode: { season: 1 + (n % 2), episode: 2 + (n % 6) } }), watchedAt: at, ...(n % 2 ? {} : { runtime: film ? raw.get(id)!.runtime : 50 }) })
  }
  for (let d = 0; d < 6; d++) watched(94997, 24 + d, 21, d)
  for (let d = 12, n = 0; d < 255; d += 2 + (d % 3), n++) if (d < 24 || d > 29) watched(seen[d % seen.length]![0], d, 20 + (d % 3), n)
  for (const [i, id] of [438631, 475557, 299534, 27205, 603, 13].entries()) watched(id, 30 + i * 37, 20, i)

  const watchedEpisodes: Record<string, number> = {}
  for (const [id, seasons, then] of seen) for (const [s, count] of [...seasons, then].entries()) for (let e = 1; e <= count; e++) watchedEpisodes[`show:${id}:s${s + 1}e${e}`] = now - 3 * day

  const played = (daysAgo: number) => ({ providerId: addonURL, bingeGroup: playedBefore, resolution: '1080p', quality: 'WEB-DL', audio: ['AAC'], date: now - daysAgo * day })
  return {
    'flow.settings.v1': {
      tmdbKey: '0'.repeat(32), onboarded: true, language: 'en-US', region: 'US',
      addons: [{ url: addonURL, name: addonManifest.name, enabled: true, manifest: addonManifest }],
      liveTV: { providers: [{ id: 'iptv', name: 'Test Channels', kind: 'm3u', url: playlistURL, enabled: true, useForVOD: false }], favouriteChannelIDs: [], recentChannelIDs: [], epgRefreshHours: 12, hideEmptyGroups: true },
      sports: { followedTeams: [{ id: '133604', name: 'Arsenal', league: 'English Premier League', sport: 'Soccer', country: 'England' }, { id: '134867', name: 'Los Angeles Lakers', league: 'NBA', sport: 'Basketball', country: 'United States' }], apiKey: '123', showScoreSpoilers: true, chooseChannelOnTap: false },
    },
    'flow.library.v1': {
      progress: {
        [key(1396)]: { ...entry(1396), episode: { season: 3, episode: 7, name: 'One Minute' }, position: 1750, duration: 2820, updatedAt: now - 3_600_000 },
        [key(693134)]: { ...entry(693134), position: 3800, duration: 10_020, updatedAt: now - 7_200_000 },
        [key(100088)]: { ...entry(100088), episode: { season: 2, episode: 3, name: 'The Path' }, position: 590, duration: 3300, updatedAt: now - day },
      },
      watchlist: [126308, 94605, 157336, 496243, 82856, 569094, 107113, 456].map((id, i) => ({ ...entry(id), addedAt: now - i * 3_600_000 })),
      favourites: [155, 1396, 603].map((id) => ({ ...entry(id), addedAt: now })),
      history: [
        { ...entry(872585), watchedAt: now - 2 * day },
        { ...entry(trending), watchedAt: now - 4 * day },
        { ...entry(155), watchedAt: now - 5 * day },
        ...[66732, 94997, 119051, 76331].map((id, i) => ({ ...entry(id), episode: { season: 1, episode: 1 }, watchedAt: now - (6 + i) * day })),
        ...plays,
      ].sort((a, b) => (b as { watchedAt: number }).watchedAt - (a as { watchedAt: number }).watchedAt),
      watchedEpisodes, ratings: {}, rewatches: {}, shuffled: {},
    },
    'flow.lastSources.v1': { byTitle: { [key(1396)]: played(0), [key(693134)]: played(0), [key(100088)]: played(1) } },
  }
}

let built: ReturnType<typeof build> | undefined
/** What the visitor's browser holds, by storage key. */
export const visitor = () => (built ??= build())
