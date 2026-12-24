import { createHash } from 'node:crypto'
import { existsSync } from 'node:fs'
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

/* What TMDB and TheSportsDB really answered, recorded once and played back, so the tests run the site's own clients on real
   answers without a key or the network. A request with no recording fails the test and says so; record it, with a TMDB key:

     E2E_RECORD=1 E2E_TMDB_KEY=… npm run e2e

   E2E_RECORD=all asks for everything again. Both need `recordedAt` below to be the day it is done, since lists of what is on
   or coming out are asked for by date. Answers are kept as they came, with their longest lists cut short (see `shorten`). */

/** The moment the recordings were made, which the pages' clocks are set to. */
export const recordedAt = '2026-12-23T12:00:00Z'

const folder = join(dirname(fileURLToPath(import.meta.url)), 'fixtures', 'recorded')
const recording = process.env.E2E_RECORD
const made = new Set<string>()

export const isRecorded = (url: URL) => url.hostname === 'api.themoviedb.org' || url.hostname === 'www.thesportsdb.com'

/** The address without the key, its parameters in order: one question, one file. */
function question(url: URL): string {
  const params = [...url.searchParams].filter(([name]) => name !== 'api_key').sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
  return `${url.hostname}${url.pathname}?${new URLSearchParams(params)}`
}

function fileFor(asked: string): string {
  const [path = ''] = asked.split('?')
  const name = path.replace(/^api\.themoviedb\.org\/3\//, '').replace(/^www\.thesportsdb\.com\/api\/v1\/json\//, 'sports-').replace(/[^a-z0-9]+/gi, '-')
  return join(folder, `${name}-${createHash('sha1').update(asked).digest('hex').slice(0, 8)}.json`)
}

const lengths: Record<string, number> = { cast: 24, guest_stars: 6, videos: 12, backdrops: 6, posters: 0, stills: 0, logos: 8, translations: 0, alternative_titles: 0 }
const crewKept = /^(Director|Writer|Screenplay|Creator|Executive Producer|Producer|Original Music Composer|Director of Photography|Novel|Story)$/

/** A film's answer lists every member of its crew and every country's services: far more than a page shows. */
function shorten(value: unknown, name = ''): unknown {
  if (Array.isArray(value)) {
    let list = value
    if (name === 'crew') list = list.filter((p) => crewKept.test(p.job)).slice(0, 24)
    // A person's own films are listed under `cast` too, and those are what their page is.
    if (name in lengths && !(name === 'cast' && list[0]?.media_type)) list = list.slice(0, lengths[name])
    if (name === 'cast' && list[0]?.media_type) list = list.filter((x) => x.vote_count > 50)
    if (name === 'release_dates_by_country') list = list.filter((c) => ['US', 'CA', 'DE', 'GB'].includes(c.iso_3166_1))
    return list.map((x) => shorten(x))
  }
  if (name === 'biography' && typeof value === 'string') return value.slice(0, 400)
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.entries(value).map(([key, inner]) => {
      const byCountry = inner && typeof inner === 'object' && !Array.isArray(inner) && 'results' in inner ? (inner as { results: unknown }) : undefined
      if (key === 'release_dates' && byCountry) return [key, { results: shorten(byCountry.results, 'release_dates_by_country') }]
      if (key === 'watch/providers' && byCountry) return [key, { results: Object.fromEntries(Object.entries(byCountry.results as object).filter(([c]) => ['US', 'CA', 'DE'].includes(c))) }]
      if ((key === 'videos' || key === 'translations') && byCountry) return [key, { results: shorten(byCountry.results, key) }]
      return [key, shorten(inner, key)]
    }))
  }
  return value
}

export interface Answer {
  status: number
  body: unknown
}

/** TMDB's lists go on for hundreds of pages, and how many of them a page asks for depends on how far a test happened to scroll.
 *  A list ends with the last page that was recorded. */
function endingWhereItDoes(url: URL, got: Answer): Answer {
  const list = got.body as { page?: number; total_pages?: number } | null
  if (recording || !list?.page || !list.total_pages || list.total_pages <= list.page) return got
  const next = new URL(url)
  next.searchParams.set('page', String(list.page + 1))
  return existsSync(fileFor(question(next))) ? got : { ...got, body: { ...list, total_pages: list.page } }
}

/** The recorded answer, or undefined when there is none. */
export async function answer(url: URL): Promise<Answer | undefined> {
  const asked = question(url)
  const file = fileFor(asked)
  if (existsSync(file) && (recording !== 'all' || made.has(file))) return endingWhereItDoes(url, JSON.parse(await readFile(file, 'utf8')) as Answer)
  if (!recording) return undefined
  const real = new URL(url)
  if (url.hostname === 'api.themoviedb.org') real.searchParams.set('api_key', process.env.E2E_TMDB_KEY ?? '')
  const response = await fetch(real)
  if (response.status !== 200 && response.status !== 404) return { status: response.status, body: await response.json().catch(() => ({})) }
  const got: Answer = { status: response.status, body: shorten(await response.json()) }
  // What people wrote on TMDB is theirs, and no test reads it.
  if (url.pathname.endsWith('/reviews')) got.body = { page: 1, results: [], total_pages: 1, total_results: 0 }
  await mkdir(folder, { recursive: true })
  // Several tests can ask the same thing at once: each writes a whole file and the last one stays.
  const part = `${file}.${process.pid}.${Math.random().toString(36).slice(2)}`
  await writeFile(part, JSON.stringify({ asked, ...got }))
  await rename(part, file)
  made.add(file)
  return got
}

/** TMDB's answer to a path, for the tests' own use. */
export async function tmdbAnswer<T>(path: string): Promise<T> {
  const got = await answer(new URL(`https://api.themoviedb.org/3${path}`))
  if (!got) throw new Error(`No recording of ${path}. See e2e/recordings.ts.`)
  return got.body as T
}

/** The titles of a recorded list, for tests that need one that was on it. */
export interface Listed {
  id: number
  title: string
  date: string
  genres: number[]
}
export async function listed(path: string): Promise<Listed[]> {
  type Row = { id: number; title?: string; name?: string; release_date?: string; first_air_date?: string; genre_ids?: number[] }
  const { results } = await tmdbAnswer<{ results: Row[] }>(path)
  return results.map((r) => ({ id: r.id, title: r.title ?? r.name ?? '', date: r.release_date ?? r.first_air_date ?? '', genres: r.genre_ids ?? [] }))
}
export const explored = (type: 'movie' | 'tv') => listed(`/trending/${type}/week?language=en-US&page=1`)

/** What a film's page was given: the one request that asks for everything. */
export const details = <T>(type: 'movie' | 'tv', id: number) =>
  tmdbAnswer<T>(`/${type}/${id}?append_to_response=credits,videos,recommendations,similar,release_dates,external_ids,images,watch/providers&include_image_language=en,en,null&language=en-US`)

/** A card's name, which starts with its title, as a pattern. */
export const card = (title: string, kind?: 'film' | 'series') => new RegExp(`^${title.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}, ${kind ? `${kind}` : ''}`)
