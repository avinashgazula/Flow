import { useQueries } from '@tanstack/react-query'
import { useMemo } from 'react'
import { q } from '../../lib/queries'
import { queryClient } from '../../lib/queryClient'
import type { EpisodeRef } from '../../lib/store/library'
import type { Episode, MediaDetail } from '../../lib/tmdb/types'
import { airedRefs } from './logic'

/* A series' episodes across every season, which Next Up, Shuffle and "mark the show watched" all need. The apps
   load every season when a series page opens; so does this, through the same season queries the episode list
   reads, so a season is fetched once and kept. Specials are left out: they are not part of what is next. */

const regularSeasons = (d: MediaDetail) => d.seasons.filter((x) => x.number > 0)

const gather = (results: { data?: Episode[]; isPending: boolean }[]) => ({ lists: results.map((r) => r.data), done: results.every((r) => !r.isPending) })

export interface ShowEpisodes {
  /** The aired episodes of the seasons that have loaded. */
  aired: EpisodeRef[]
  /** Every season has answered (or failed to). Until then `aired` may be short. */
  ready: boolean
}

/** Target seasons needed to determine `nextUp`: if nothing is watched, the first regular season;
 *  otherwise the furthest watched season and the next regular season after it (at most 2 seasons). */
export function targetSeasonNumbers(seasons: { number: number }[], seen: readonly EpisodeRef[] = []): number[] {
  const regular = seasons.map((s) => s.number).filter((n) => n > 0).sort((a, b) => a - b)
  if (regular.length === 0) return []
  if (seen.length === 0) return [regular[0]!]
  const furthest = seen.reduce((max, e) => (e.season > max ? e.season : max), regular[0]!)
  const idx = regular.indexOf(furthest)
  if (idx < 0) return [regular[0]!]
  return idx + 1 < regular.length ? [furthest, regular[idx + 1]!] : [furthest]
}

export function useShowEpisodes(d: MediaDetail | undefined, on: boolean, today: string, seen: readonly EpisodeRef[] = []): ShowEpisodes {
  const targets = d && on ? targetSeasonNumbers(d.seasons, seen) : []
  const { lists, done } = useQueries({ queries: targets.map((n) => q.season(d!.id, n)), combine: gather })
  const aired = useMemo(() => airedRefs(lists.flatMap((l) => l ?? []), today), [lists, today])
  return { aired, ready: !on || !d || done }
}

/** Every regular season's episodes, from the cache or the network, for a click that needs the whole list now. A season
 *  that can't be read is left out. */
export async function fetchEpisodes(d: MediaDetail): Promise<Episode[]> {
  const lists = await Promise.all(regularSeasons(d).map((x) => queryClient.ensureQueryData(q.season(d.id, x.number)).catch(() => [] as Episode[])))
  return lists.flat()
}
