import { del, get, set } from 'idb-keyval'

/* What Simkl last said about the viewer's library, kept in this browser so that a sync only asks what changed, as the
   apps do (FlowKit's SimklLibrary). Simkl allows an account a few hundred requests a day, and turns off an app that
   downloads whole libraries again and again: first `/sync/activities` says when each part last changed, and then only
   the parts that moved are read, from that moment on. The rows are kept as Simkl sends them, less what isn't used. */

type Json = Record<string, any>
type Ask = (path: string, query?: Record<string, string>) => Promise<unknown>

export interface SimklKept {
  /** A hash of the sign-in this was read with, and whose account that is. A renewed sign-in changes the first alone. */
  signIn: string
  account?: number
  /** `/sync/activities` as it was before the rest was read. */
  activities: Json
  /** By Simkl's own number, which is all its list of what is left gives. */
  movies: Record<string, Json>
  shows: Record<string, Json>
  playback: unknown
}

/** Where it is kept. One for the page: it also remembers when the day's allowance has run out. */
export interface SimklKeep {
  read(): Promise<SimklKept | undefined>
  write(kept: SimklKept | undefined): Promise<void>
  /** Nothing is asked before this time (ms): it would be refused. */
  limitedUntil: number
}

export function memoryKeep(): SimklKeep {
  let held: SimklKept | undefined
  return {
    limitedUntil: 0,
    read: async () => held,
    write: async (kept) => void (held = kept),
  }
}

const place = 'flow.simkl.v1'

export function browserKeep(): SimklKeep {
  let held: SimklKept | undefined
  let looked = false
  return {
    limitedUntil: 0,
    async read() {
      if (looked) return held
      looked = true
      try {
        held = await get<SimklKept>(place)
      } catch {
        // No storage here (a private window): the library is then read once for each visit.
      }
      return held
    },
    async write(kept) {
      looked = true
      held = kept
      try {
        await (kept ? set(place, kept) : del(place))
      } catch {
        // Not saved: the next visit reads it whole.
      }
    },
  }
}

const obj = (v: unknown): v is Json => typeof v === 'object' && v !== null && !Array.isArray(v)
const time = (activities: Json, path: string[]): string | undefined => {
  const found = path.reduce<unknown>((v, k) => (obj(v) ? v[k] : undefined), activities)
  return typeof found === 'string' ? found : undefined
}

/** Whether a part changed. One that isn't named says nothing, so it counts as changed. */
const moved = (path: string[], old: Json, now: Json) => time(now, path) === undefined || time(old, path) !== time(now, path)

/** Whether titles were added to a kind of title or changed in it. Ratings, places and removals have times of their own. */
const listsMoved = (kind: string, old: Json, now: Json) =>
  !obj(now[kind]) || Object.keys(now[kind]).some((k) => !['all', 'rated_at', 'playback', 'removed_from_list'].includes(k) && moved([kind, k], old, now))

type Kind = 'movies' | 'shows'
const one = { movies: 'movie', shows: 'show' } as const
const part = { movies: 'movies', shows: 'tv_shows' } as const
const statuses = { movies: ['plantowatch', 'completed', 'dropped'], shows: ['watching', 'plantowatch', 'hold', 'completed', 'dropped'] } as const

/** An answer Marquee can't make sense of. */
class Unreadable extends Error {}

/** The titles in an answer about one kind of title. Simkl says an empty library in several ways: nothing at all, `null`, an empty
 *  list or object, or the kind with nothing in it. Anything else isn't an empty library, and taking it for one emptied what was
 *  kept and moved on as if it had been read. */
function rowsOf(body: unknown, kind: Kind): Json[] {
  if (body === null || body === undefined || (Array.isArray(body) && body.length === 0)) return []
  if (obj(body)) {
    if (Array.isArray(body[kind])) return body[kind].filter(obj)
    if (body[kind] === null || (!(kind in body) && Object.keys(body).every((k) => ['shows', 'movies', 'anime'].includes(k)))) return []
  }
  throw new Unreadable()
}

/** Resume points: a list, or nothing. */
function placesOf(body: unknown): unknown {
  if (body === null || body === undefined || (Array.isArray(body) && body.every(obj)) || (obj(body) && Object.keys(body).length === 0)) return body
  throw new Unreadable()
}
const number = (media: unknown): string | undefined => {
  const id = obj(media) && obj(media.ids) ? (media.ids.simkl ?? media.ids.simkl_id) : undefined
  return id === undefined || id === null ? undefined : String(id)
}

function byNumber(body: unknown, kind: Kind): Record<string, Json> {
  const out: Record<string, Json> = {}
  for (const row of rowsOf(body, kind)) {
    const media = row[one[kind]]
    if (!obj(media) || !obj(media.ids)) continue
    const key = number(media) ?? `tmdb ${media.ids.tmdb}`
    out[key] = {
      status: row.status,
      last_watched_at: row.last_watched_at,
      added_to_watchlist_at: row.added_to_watchlist_at,
      ...(row.seasons ? { seasons: row.seasons } : {}),
      [one[kind]]: { title: media.title, year: media.year, ids: { simkl: media.ids.simkl, tmdb: media.ids.tmdb } },
    }
  }
  return out
}

/** How a library is asked for: the shows with their episodes and when each was watched. */
const queryOf = (kind: Kind): Record<string, string> => (kind === 'shows' ? { extended: 'full', episode_watched_at: 'yes' } : {})

/** A whole kind of title, or one list of it at a time when Simkl finds it too much for one answer (a 400). */
async function whole(ask: Ask, kind: Kind, tooMuch: (error: unknown) => boolean): Promise<Record<string, Json>> {
  try {
    return byNumber(await ask(`/sync/all-items/${kind}`, queryOf(kind)), kind)
  } catch (error) {
    if (!tooMuch(error)) throw error
    let all: Record<string, Json> = {}
    for (const status of statuses[kind]) all = { ...all, ...byNumber(await ask(`/sync/all-items/${kind}/${status}`, queryOf(kind)), kind) }
    return all
  }
}

async function left(ask: Ask, kind: Kind): Promise<Set<string>> {
  const rows = rowsOf(await ask(`/sync/all-items/${kind}`, { extended: 'simkl_ids_only' }), kind)
  const numbers = new Set(rows.map((r) => number(r[one[kind]] ?? r)).filter((n) => n !== undefined))
  // An answer that can't be read isn't an empty library.
  if (numbers.size !== rows.length) throw new Unreadable()
  return numbers
}

/** The library as Simkl has it now. It is kept only once everything arrived, so a part that failed is asked for again
 *  from the same moment. */
export async function readSimklLibrary(keep: SimklKeep, signIn: string, ask: Ask, on: { tooMuch: (error: unknown) => boolean; unreadable: () => Error }): Promise<SimklKept> {
  try {
    return await read(keep, signIn, ask, on.tooMuch)
  } catch (error) {
    throw error instanceof Unreadable ? on.unreadable() : error
  }
}

async function read(keep: SimklKeep, signIn: string, ask: Ask, tooMuch: (error: unknown) => boolean): Promise<SimklKept> {
  let known = await keep.read()
  // Before anything else: a change made while the rest is on its way is then newer than this, and found next time.
  const answer = await ask('/sync/activities')
  const activities = obj(answer) ? answer : {}
  const accountOf = async () => {
    const settings = await ask('/users/settings')
    return obj(settings) && obj(settings.account) && typeof settings.account.id === 'number' ? settings.account.id : undefined
  }
  if (known && known.signIn !== signIn) {
    // Another sign-in may be another person's, or the same one renewed.
    const account = await accountOf()
    known = account !== undefined && account === known.account ? { ...known, signIn } : undefined
  }
  const since = known && time(known.activities, ['all'])
  if (!known || !since) {
    // One after the other, as Simkl asks for whole libraries.
    const shows = await whole(ask, 'shows', tooMuch)
    const movies = await whole(ask, 'movies', tooMuch)
    const playback = placesOf(await ask('/sync/playback'))
    const next: SimklKept = { signIn, account: await accountOf(), activities, shows, movies, playback }
    await keep.write(next)
    return next
  }
  // An account that had activity has a time for it. Without one there is no telling what changed, or from when to ask next time.
  if (time(activities, ['all']) === undefined) throw new Unreadable()
  const before = known.activities
  if (!moved(['all'], before, activities)) {
    if (known !== (await keep.read())) await keep.write(known)
    return known
  }
  const next: SimklKept = { ...known, activities }
  for (const kind of ['shows', 'movies'] as const) {
    if (listsMoved(part[kind], before, activities)) {
      next[kind] = { ...next[kind], ...byNumber(await ask(`/sync/all-items/${kind}`, { ...queryOf(kind), date_from: since }), kind) }
    }
    // What was taken off the lists isn't in that answer. The numbers of what is left are, in one of their own.
    if (moved([part[kind], 'removed_from_list'], before, activities)) {
      const numbers = await left(ask, kind)
      next[kind] = Object.fromEntries(Object.entries(next[kind]).filter(([n]) => numbers.has(n)))
    }
  }
  if (['tv_shows', 'anime', 'movies'].some((k) => moved([k, 'playback'], before, activities))) next.playback = placesOf(await ask('/sync/playback'))
  await keep.write(next)
  return next
}
