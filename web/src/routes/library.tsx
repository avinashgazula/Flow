import { createFileRoute } from '@tanstack/react-router'
import { LibraryScreen } from '../features/library/LibraryScreen'
import { parseListSort, type LibraryList } from '../features/library/logic'
import type { MediaType } from '../lib/tmdb/types'

const lists = new Set<LibraryList>(['continue', 'watchlist', 'favourites', 'history', 'upcoming', 'sports', 'stats'])

export interface LibrarySearch {
  /** One whole list instead of the overview. */
  list?: LibraryList
  type?: MediaType
  sort?: string
  /** One list shelf (Trakt, MDBList or a server's library) as a whole grid: the shelf's id. */
  shelf?: string
}

export const Route = createFileRoute('/library')({
  validateSearch: (search: Record<string, unknown>): LibrarySearch => ({
    list: typeof search.list === 'string' && lists.has(search.list as LibraryList) ? (search.list as LibraryList) : undefined,
    type: search.type === 'show' ? 'show' : search.type === 'movie' ? 'movie' : undefined,
    sort: typeof search.sort === 'string' ? search.sort : undefined,
    shelf: typeof search.shelf === 'string' && search.shelf ? search.shelf : undefined,
  }),
  component: Library,
})

function Library() {
  const search = Route.useSearch()
  return <LibraryScreen list={search.list} type={search.type} sort={parseListSort(search.sort)} shelf={search.shelf} />
}
