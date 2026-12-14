import { useQuery } from '@tanstack/react-query'
import { RatingMark } from '../../components/RatingMark'
import { scope } from '../../lib/queries'
import { ratingLink, ratingTitle, scoreText, shownSources, spokenScore, type Ratings as Scores, type RatingSource } from '../../lib/ratings/sources'
import { useSettings } from '../../lib/store/settings'
import type { MediaDetail } from '../../lib/tmdb/types'
import { ratingColumns } from './logic'
import s from './DetailScreen.module.css'

/** More scores than this say the same thing again. */
const most = 3

/** The first three scores Settings → Metadata chooses, in its order: each the site's mark and its number on one line, in columns of one width (so a score arriving late takes an empty one and nothing moves). TMDB's own score is there at once; the rest (MDBList, with the viewer's key)
 *  join it when they arrive. A score is a link to that site's page for the title unless Settings turns that off. */
export function Ratings({ detail: d, ready }: { detail: MediaDetail; ready: boolean }) {
  const chosen = useSettings((x) => x.ratingsShown)
  const links = useSettings((x) => x.tapRatingOpensReviews !== false)
  const mdblist = useSettings((x) => !!x.mdblistKey?.trim())
  const trakt = useSettings((x) => !!x.traktClientID.trim())
  const { data } = useQuery({
    queryKey: [...scope(), 'ratings', d.type, d.id, mdblist, trakt],
    queryFn: ({ signal }) => import('../../lib/ratings/load').then((m) => m.loadRatings(d, signal)),
    enabled: ready,
    staleTime: 24 * 60 * 60_000,
  })
  const ratings: Scores = data ?? { tmdb: d.rating, tmdbVotes: d.voteCount }
  const shown = shownSources(chosen).flatMap((source) => {
    const text = scoreText(source, ratings)
    return text ? [{ source, text }] : []
  }).slice(0, most)
  if (shown.length === 0) return null
  // Columns for every score Settings asks for, not only those in yet, so one arriving late fills a place and nothing moves.
  const total = Math.min(most, Math.max(shown.length, shownSources(chosen).length))
  const columns = { '--rating-cols': ratingColumns(total, 4), '--rating-cols-wide': ratingColumns(total, 6) } as React.CSSProperties

  return (
    <ul className={s.ratings} style={columns} aria-label="Ratings">
      {shown.map(({ source, text }) => {
        const href = links ? ratingLink(source, { type: d.type, title: d.title, tmdb: d.id, imdb: d.imdb }) : undefined
        const spoken = spokenScore(source, text) + votesFor(source, ratings)
        const inside = (
          <>
            <RatingMark source={source} className={s.mark} />
            <b className={s.score} aria-hidden="true">{text}</b>
            <span className="sr-only">{href ? `${spoken}. Opens ${ratingTitle(source)}.` : spoken}</span>
          </>
        )
        return (
          <li key={source}>
            {href ? (
              <a href={href} target="_blank" rel="noreferrer" title={ratingTitle(source)}>
                {inside}
              </a>
            ) : (
              <div className={s.plain} title={ratingTitle(source)}>
                {inside}
              </div>
            )}
          </li>
        )
      })}
    </ul>
  )
}

const compact = new Intl.NumberFormat('en', { notation: 'compact' })

/** ", from 640K votes" for the sources that report a count. */
function votesFor(source: RatingSource, r: Scores): string {
  const votes = source === 'imdb' ? r.imdbVotes : source === 'tmdb' ? r.tmdbVotes : undefined
  return votes ? `, from ${compact.format(votes)} votes` : ''
}
