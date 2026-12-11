import { createFileRoute } from '@tanstack/react-router'
import { ExploreScreen } from '../features/explore/ExploreScreen'
import { parseFilters, type FilterSearch } from '../features/explore/filters'
import { parseSort } from '../features/explore/sorts'
import type { MediaType } from '../lib/tmdb/types'

export interface ExploreSearch extends FilterSearch {
  type?: MediaType
  sort?: string
  genre?: number
}

const releaseWindows = new Set(['last30', 'last90', 'next30', 'next180'])
const ratingSteps = new Set([5, 6, 7, 8, 9])

const whole = (value: unknown): number | undefined => {
  const n = typeof value === 'number' ? value : typeof value === 'string' && /^\d+$/.test(value.trim()) ? Number(value) : NaN
  return Number.isSafeInteger(n) ? n : undefined
}

function validateExploreSearch(search: Record<string, unknown>): ExploreSearch {
  const maxYear = new Date().getFullYear() + 2
  const year = (v: unknown) => {
    const n = whole(v)
    return n !== undefined && n >= 1920 && n <= maxYear ? n : undefined
  }
  const win = typeof search.window === 'string' && releaseWindows.has(search.window) ? search.window : undefined
  let from = win ? undefined : year(search.from)
  let to = win ? undefined : year(search.to)
  if (from !== undefined && to !== undefined && from > to) [from, to] = [to, from]
  const rating = whole(search.rating)
  const lang = typeof search.lang === 'string' ? search.lang.trim().toLowerCase() : ''
  const rawProviders = typeof search.providers === 'number' ? String(search.providers) : typeof search.providers === 'string' ? search.providers : ''
  const providers: number[] = []
  for (const part of rawProviders.split(',')) {
    const id = whole(part)
    if (id && !providers.includes(id)) providers.push(id)
  }
  const limited = providers.slice(0, 24)
  return {
    type: search.type === 'show' ? 'show' : search.type === 'movie' ? 'movie' : undefined,
    sort: typeof search.sort === 'string' ? search.sort : undefined,
    genre: search.genre !== undefined ? Number(search.genre) || undefined : undefined,
    ...(win ? { window: win } : { ...(from !== undefined ? { from } : {}), ...(to !== undefined ? { to } : {}) }),
    ...(rating !== undefined && ratingSteps.has(rating) ? { rating } : {}),
    ...(/^[a-z]{2,3}$/.test(lang) ? { lang } : {}),
    ...(limited.length ? { providers: limited.length === 1 ? limited[0] : limited.join(',') } : {}),
  }
}

export const Route = createFileRoute('/explore')({
  // The filters are checked and rewritten in their canonical form, so a bad or hand-edited link still opens
  // Explore with the parts that make sense, and the address always reads the same for the same filters.
  validateSearch: validateExploreSearch,
  component: Explore,
})

function Explore() {
  const search = Route.useSearch()
  return <ExploreScreen type={search.type ?? 'movie'} sort={parseSort(search.sort)} genre={search.genre} filters={parseFilters(search)} />
}
