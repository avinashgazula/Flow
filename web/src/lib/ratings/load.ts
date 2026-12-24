import { settingsStore } from '../store/settings'
import type { MediaDetail } from '../tmdb/types'
import { mdblistRatings, mergeRatings, traktRating } from './mdblist'
import type { Ratings } from './sources'

/* A title page's scores, as FlowKit's CatalogService.ratings: MDBList's (with the viewer's key), filled in with TMDB's
   own score from the details and with Trakt's community score when MDBList lacks it. Every source fails on its own:
   a title with only TMDB's score still shows that one. */

type Subject = Pick<MediaDetail, 'type' | 'id' | 'imdb' | 'rating' | 'voteCount'>

export async function loadRatings(d: Subject, signal?: AbortSignal): Promise<Ratings> {
  const s = settingsStore.get()
  const own: Ratings = { tmdb: d.rating, tmdbVotes: d.voteCount }
  const key = s.mdblistKey?.trim()
  const clientID = s.traktClientID.trim()
  const [found, trakt] = await Promise.all([
    key ? mdblistRatings(d.type, d.id, key, { signal }).catch(() => ({})) : Promise.resolve<Ratings>({}),
    clientID && d.imdb ? traktRating(d.type, d.imdb, clientID, { signal }).catch(() => undefined) : Promise.resolve(undefined),
  ])
  let ratings = mergeRatings(found, own)
  if (ratings.trakt === undefined && trakt !== undefined) ratings = { ...ratings, trakt }
  return ratings
}
