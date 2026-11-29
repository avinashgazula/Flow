import { SectionHeader } from '../../components/SectionHeader'
import { useSettings } from '../../lib/store/settings'
import { userLocale } from '../../lib/time'
import type { MediaDetail } from '../../lib/tmdb/types'
import { aboutRows, formatDay } from './logic'
import s from './DetailScreen.module.css'

/** Everything factual about a title in one table at the foot of its page: the essentials (release, runtime, seasons,
 *  director, rating) always, and with About on in Settings the rest (status, language, country, budget, revenue,
 *  production companies, network), as the apps list them. Then what only a page has room for: the next episode and
 *  links out. */
export function About({ detail: d }: { detail: MediaDetail }) {
  const full = useSettings((x) => x.showAboutSection)
  const rows = aboutRows(d, { full, locale: userLocale })
  const extra: { label: string; value: string }[] = []
  if (full && d.nextEpisode) extra.push({ label: 'Next Episode', value: `S${d.nextEpisode.season} E${d.nextEpisode.number} · ${formatDay(d.nextEpisode.airDate, userLocale) ?? 'soon'}` })
  const kind = d.type === 'movie' ? 'movie' : 'tv'
  return (
    <section className={s.section} aria-labelledby="about-title">
      <SectionHeader id="about-title" title="About" />
      <dl className={s.facts}>
        {[...rows, ...extra].map(({ label, value, ...rest }) => (
          <div key={label} data-wide={'wide' in rest ? '' : undefined}>
            <dt>{label}</dt>
            <dd>{value}</dd>
          </div>
        ))}
        {d.imdb && (
          <div>
            <dt>Links</dt>
            <dd className={s.links}>
              <a className="quiet-link" href={`https://www.imdb.com/title/${d.imdb}/`} target="_blank" rel="noreferrer">
                IMDb
              </a>
              <a className="quiet-link" href={`https://www.themoviedb.org/${kind}/${d.id}`} target="_blank" rel="noreferrer">
                TMDB
              </a>
              <a className="quiet-link" href={`https://trakt.tv/search/tmdb/${d.id}?id_type=${d.type === 'movie' ? 'movie' : 'show'}`} target="_blank" rel="noreferrer">
                Trakt
              </a>
            </dd>
          </div>
        )}
      </dl>
    </section>
  )
}
