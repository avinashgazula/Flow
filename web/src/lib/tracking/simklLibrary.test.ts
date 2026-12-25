import { beforeEach, describe, expect, it } from 'vitest'
import { createSimklClient, simklBackend } from './simkl'
import { memoryKeep, type SimklKeep } from './simklLibrary'

/* A sync asks Simkl what changed and reads that alone: Simkl turns off an app that downloads whole libraries again and
   again. The apps' SimklLibraryTests check the same rules. */

type Answer = { status?: number; json?: unknown; headers?: Record<string, string> }
type Routes = Record<string, (query: URLSearchParams) => Answer>

const first = {
  all: '2026-12-01T00:00:00Z',
  tv_shows: { all: 'a', watching: 'w1', removed_from_list: 'r1', playback: 'p1', rated_at: 'x' },
  anime: { playback: 'p1' },
  movies: { all: 'a', completed: 'c1', removed_from_list: 'r1', playback: 'p1' },
}
const later = '2026-12-02T00:00:00Z'
const severance = { status: 'watching', show: { title: 'Severance', ids: { simkl: 11, tmdb: '95396' } }, seasons: [{ number: 1, episodes: [{ number: 1, watched_at: '2026-11-02T00:00:00Z' }] }] }
const planned = { status: 'plantowatch', added_to_watchlist_at: '2026-11-03T00:00:00Z', show: { title: 'Planned', ids: { simkl: 12, tmdb: 4 } } }
const film = (simkl: number, tmdb: number) => ({ status: 'completed', last_watched_at: '2026-11-01T00:00:00Z', movie: { title: `Film ${tmdb}`, ids: { simkl, tmdb } } })

let keep: SimklKeep
let clock: number
beforeEach(() => {
  keep = memoryKeep()
  clock = 1_000_000
})

function account(changes: Routes = {}, token = 't') {
  const asked: string[] = []
  const routes: Routes = {
    '/sync/activities': () => ({ json: first }),
    '/users/settings': () => ({ json: { account: { id: 42 } } }),
    '/sync/all-items/shows': () => ({ json: { shows: [severance, planned] } }),
    '/sync/all-items/movies': () => ({ json: { movies: [film(21, 603)] } }),
    '/sync/playback': () => ({ json: [] }),
    ...changes,
  }
  const fetcher = (async (url: string) => {
    const u = new URL(url)
    const extra = ['date_from', 'extended'].flatMap((k) => (u.searchParams.has(k) ? [`${k}=${u.searchParams.get(k)}`] : []))
    asked.push([u.pathname, ...extra].join(' '))
    const { status = 200, json, headers } = routes[u.pathname]?.(u.searchParams) ?? { status: 404 }
    return new Response(JSON.stringify(json ?? null), { status, headers })
  }) as typeof fetch
  const client = createSimklClient({ clientID: () => 'cid', accessToken: () => token }, fetcher, () => clock, keep)
  return { asked, client, pull: () => simklBackend(client, () => true).pull({ full: true, limit: 100 }) }
}

describe('reading Simkl’s library', () => {
  it('reads each part once, and from then on asks one question when nothing is new', async () => {
    const one = account()
    const pulled = await one.pull()
    expect(one.asked).toEqual(['/sync/activities', '/sync/all-items/shows extended=full', '/sync/all-items/movies', '/sync/playback', '/users/settings'])
    expect(pulled.watchlist.map((e) => e.tmdb)).toEqual([4])
    expect(pulled.history.map((e) => e.tmdb)).toEqual([95396, 603])
    const two = account()
    expect(await two.pull()).toEqual(pulled)
    expect(two.asked).toEqual(['/sync/activities'])
  })

  it('reads only the part that moved, from the moment of the last look', async () => {
    await account().pull()
    const next = account({
      '/sync/activities': () => ({ json: { ...first, all: later, movies: { ...first.movies, completed: 'c2' } } }),
      '/sync/all-items/movies': () => ({ json: { movies: [film(22, 13)] } }),
    })
    expect((await next.pull()).history.map((e) => e.tmdb)).toEqual([95396, 603, 13])
    expect(next.asked).toEqual(['/sync/activities', '/sync/all-items/movies date_from=2026-12-01T00:00:00Z'])
  })

  it('reads the resume points alone when only those moved, and nothing for a rating', async () => {
    await account().pull()
    const next = account({ '/sync/activities': () => ({ json: { ...first, all: later, tv_shows: { ...first.tv_shows, playback: 'p2', rated_at: 'y' } } }) })
    await next.pull()
    expect(next.asked).toEqual(['/sync/activities', '/sync/playback'])
  })

  it('lets go of a title taken off the lists, but not on an answer it can’t read', async () => {
    await account().pull()
    const gone = () => ({ json: { ...first, all: later, tv_shows: { ...first.tv_shows, removed_from_list: 'r2' } } })
    await expect(account({ '/sync/activities': gone, '/sync/all-items/shows': () => ({ json: { shows: [{ odd: 1 }] } }) }).pull()).rejects.toMatchObject({ kind: 'server' })
    expect(Object.keys((await keep.read())!.shows)).toHaveLength(2)
    const next = account({ '/sync/activities': gone, '/sync/all-items/shows': () => ({ json: { shows: [{ show: { ids: { simkl: 11 } } }] } }) })
    expect((await next.pull()).watchlist).toEqual([])
    expect(next.asked).toEqual(['/sync/activities', '/sync/all-items/shows extended=simkl_ids_only'])
  })

  it('keeps the library, and where it had got to, on a 200 that makes no sense', async () => {
    await account().pull()
    const before = structuredClone(await keep.read())
    const changed = { ...first, all: later, tv_shows: { ...first.tv_shows, watching: 'w2' }, movies: { ...first.movies, removed_from_list: 'r2', completed: 'c2', playback: 'p2' } }
    const good: Routes = { '/sync/activities': () => ({ json: changed }) }
    for (const nonsense of [{ unexpected: true }, { error: 'x' }, 'busy', 7, [1], { shows: 'x', movies: 'x' }]) {
      for (const path of ['/sync/activities', '/sync/all-items/shows', '/sync/all-items/movies', '/sync/playback']) {
        await expect(account({ ...good, [path]: () => ({ json: nonsense }) }).pull(), `${path} ${JSON.stringify(nonsense)}`).rejects.toMatchObject({ kind: 'server' })
        expect(await keep.read()).toEqual(before)
      }
    }
  })

  it('takes each way Simkl says a library is empty', async () => {
    const gone = () => ({ json: { ...first, all: later, movies: { ...first.movies, removed_from_list: 'r2' } } })
    for (const empty of [null, {}, [], { movies: [] }, { movies: null }, { anime: [] }]) {
      keep = memoryKeep()
      await account().pull()
      await account({ '/sync/activities': gone, '/sync/all-items/movies': () => ({ json: empty }) }).pull()
      expect((await keep.read())!.movies, JSON.stringify(empty)).toEqual({})
      expect(Object.keys((await keep.read())!.shows)).toHaveLength(2)
    }
  })

  it('asks again from the same moment for a part that failed', async () => {
    await account().pull()
    const moved = () => ({ json: { ...first, all: later, movies: { ...first.movies, completed: 'c2' } } })
    await expect(account({ '/sync/activities': moved, '/sync/all-items/movies': () => ({ status: 503 }) }).pull()).rejects.toMatchObject({ kind: 'server' })
    const next = account({ '/sync/activities': moved })
    await next.pull()
    expect(next.asked[1]).toBe('/sync/all-items/movies date_from=2026-12-01T00:00:00Z')
  })

  it('keeps the library when the sign-in is renewed, and not when it is another person’s', async () => {
    await account().pull()
    const renewed = account({}, 't2')
    await renewed.pull()
    expect(renewed.asked).toEqual(['/sync/activities', '/users/settings'])
    const other = account({ '/users/settings': () => ({ json: { account: { id: 7 } } }), '/sync/all-items/shows': () => ({}) }, 't3')
    expect((await other.pull()).watchlist).toEqual([])
  })

  it('stops asking once the day’s allowance is used, until Simkl says there is more', async () => {
    const spent = account({ '/sync/activities': () => ({ status: 429, json: { error: 'user_limit_exceeded' }, headers: { 'Retry-After': '7200' } }) })
    for (let i = 0; i < 3; i++) await expect(spent.pull()).rejects.toMatchObject({ kind: 'rate', message: expect.stringContaining('today') })
    expect(spent.asked).toEqual(['/sync/activities'])
    clock += 7_201_000
    const next = account()
    await next.pull()
    expect(next.asked).toHaveLength(5)
  })

  it('tries again at once after too much in one second', async () => {
    await expect(account({ '/sync/activities': () => ({ status: 429, json: { error: 'rate_limit' } }) }).pull()).rejects.toMatchObject({ kind: 'rate' })
    const next = account()
    await next.pull()
    expect(next.asked).toHaveLength(5)
  })

  it('reads a library too large for one answer one list at a time', async () => {
    const large = account({
      '/sync/all-items/shows': () => ({ status: 400, json: { error: 'max_items' } }),
      '/sync/all-items/shows/watching': () => ({ json: { shows: [severance] } }),
      '/sync/all-items/shows/plantowatch': () => ({ json: { shows: [planned] } }),
      '/sync/all-items/shows/hold': () => ({}),
      '/sync/all-items/shows/completed': () => ({}),
      '/sync/all-items/shows/dropped': () => ({}),
    })
    expect((await large.pull()).shows!.map((s) => s.tmdb).sort()).toEqual([4, 95396])
  })
})
