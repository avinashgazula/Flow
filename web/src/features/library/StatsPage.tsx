import { useQueries } from '@tanstack/react-query'
import '../home/installCardMenu'
import { Link } from '@tanstack/react-router'
import { useState } from 'react'
import { PosterItem } from '../../components/TitleCards'
import { q } from '../../lib/queries'
import { computeStats, durationText, histogramTitle, statsLead, statsPeriods, type Granularity, type StatsPeriod, type WatchStats } from '../../lib/stats'
import { useLibrary } from '../../lib/store/library'
import { userLocale } from '../../lib/time'
import { Segmented, StateView } from '../explore/Controls'
import { Section, Toolbar } from '../explore/PageHead'
import { bars, firstWeekday, habitLines, leadSentence, shownLabels, undatedNote } from './statsView'
import s from './StatsPage.module.css'

/* Stats, as the apps' "Your Year in Marquee": what you have watched, from History. The sums are in lib/stats.ts (a port of
   FlowKit's WatchStats); statsView.ts words them. Plays made before this version recorded no length, so a title's typical
   runtime is asked of TMDB for them (the most recent 300 titles; anything beyond uses the usual lengths). */

/** Titles to look up for runtimes, most recent first. */
const lookupLimit = 300

export default function StatsPage() {
  const [period, setPeriod] = useState<StatsPeriod>('thisYear')
  const history = useLibrary((l) => l.history)

  // Distinct titles with a play that recorded no length, or that a tracker sent with no picture or genres, newest first.
  const unknown = [...new Map(history.filter((e) => !e.runtime || !e.item.poster || !e.item.genres?.length).map((e) => [e.key, e.item])).values()].slice(0, lookupLimit)
  const details = useQueries({ queries: unknown.map((item) => q.detail(item.type, item.id)) })
  const runtimes = new Map<string, number>(unknown.flatMap((item, i) => (details[i]?.data?.runtime && !details[i]?.isPlaceholderData ? [[`${item.type}:${item.id}`, details[i]!.data!.runtime!] as const] : [])))
  const settled = details.every((d) => !d.isPending || d.fetchStatus === 'idle')

  if (history.length === 0) {
    return (
      <StateView
        title="No History Yet"
        message={
          <>
            Watch something, or connect Trakt in{' '}
            <Link to="/settings" hash="account">
              Settings → Account
            </Link>
            , and your stats appear here.
          </>
        }
      />
    )
  }

  const found = new Map(unknown.map((item, i) => [`${item.type}:${item.id}`, details[i]?.data]))
  const whole = history.map((e) => {
    const d = found.get(e.key)
    if (!d || (e.item.poster && e.item.genres?.length)) return e
    return { ...e, item: { ...e.item, poster: e.item.poster ?? d.poster, backdrop: e.item.backdrop ?? d.backdrop, genres: e.item.genres?.length ? e.item.genres : (d.genres ?? []) } }
  })
  const stats = computeStats(period, whole, { runtimeOf: (key) => runtimes.get(key), weekStart: firstWeekday(userLocale) })
  const items = new Map(whole.map((e) => [e.key, e.item]))

  return (
    <div>
      <Toolbar>
        <Segmented options={statsPeriods} value={period} onChange={setPeriod} label="Period" />
      </Toolbar>
      {stats.isEmpty ? (
        <StateView title="Nothing Watched" message={`There’s no history for ${statsPeriods.find((p) => p.id === period)!.label.toLowerCase()}. Try another period.`} />
      ) : (
        <>
          <Lead stats={stats} settled={settled} />
          {stats.histogram.length > 0 && <Histogram stats={stats} />}
          {stats.topGenres.length > 0 && <Genres stats={stats} />}
          <ReturnedTo stats={stats} items={items} />
          {stats.longestStreak > 0 && <Habits stats={stats} />}
        </>
      )}
    </div>
  )
}

/** The whole answer in one sentence, set as the page's lead: how long, then what it was. */
function Lead({ stats, settled }: { stats: WatchStats; settled: boolean }) {
  return (
    <p className={s.lead} aria-busy={!settled || undefined}>
      <span className={s.leadIntro}>{statsLead[stats.period]}</span> <strong className="num">{durationText(stats.totalMinutes)}</strong>
      <span className={`${s.leadRest} num`}>
        <span className="sr-only">: </span>
        {leadSentence(stats)}.
      </span>
    </p>
  )
}

function Histogram({ stats }: { stats: WatchStats }) {
  const granularity: Granularity = stats.histogramGranularity
  const columns = bars(stats.histogram)
  const labels = shownLabels(stats.histogram.length)
  const label = (start: number) => axisLabel(start, granularity, userLocale)
  return (
    <Section id="stats-hours" title={histogramTitle[granularity]}>
      <figure className={s.chart}>
        <div className={s.bars} data-crowded={stats.histogram.length > 12 || undefined} role="list" aria-label={histogramTitle[granularity]}>
          {stats.histogram.map((b, i) => (
            <div key={b.start} className={s.column} role="listitem" aria-label={`${longLabel(b.start, granularity, userLocale)}, ${hours(b.minutes)}`} data-current={b.isCurrent || undefined}>
              <span className={s.plot} style={{ '--h': columns[i]!.toFixed(4) } as React.CSSProperties} aria-hidden="true">
                <span className={`${s.value} num`}>{b.minutes > 0 ? hours(b.minutes) : ''}</span>
                <span className={s.bar} data-empty={b.minutes === 0 || undefined} />
              </span>
              <span className={`${s.axis} num`} aria-hidden="true">
                {labels[i] ? label(b.start) : ''}
              </span>
            </div>
          ))}
        </div>
      </figure>
      {stats.undatedPlays > 0 && <p className={s.note}>{undatedNote(stats.undatedPlays)}</p>}
    </Section>
  )
}

function Genres({ stats }: { stats: WatchStats }) {
  return (
    <Section id="stats-genres" title="Top Genres">
      <ol className={s.genres}>
        {stats.topGenres.map((g) => {
          const percent = Math.round(g.share * 100)
          return (
            <li key={g.name} className={s.genre} aria-label={`${g.name}, ${percent} percent`}>
              <span className={s.genreName}>{g.name}</span>
              <span className={`${s.genrePercent} num`}>{percent}%</span>
            </li>
          )
        })}
      </ol>
    </Section>
  )
}

function ReturnedTo({ stats, items }: { stats: WatchStats; items: Map<string, import('../../lib/tmdb/types').MediaItem> }) {
  const titles = stats.returnedTo.flatMap((c) => {
    const item = items.get(c.key)
    return item ? [{ item, days: c.days }] : []
  })
  if (!titles.length) return null
  return (
    <Section id="stats-shows" title="You Kept Coming Back To">
      <ul className={s.posters}>
        {titles.map(({ item, days }) => (
          <PosterItem key={item.id} item={item} meta={`${days.toLocaleString()} days`} marked={false} sizes="(max-width: 720px) 112px, 180px" />
        ))}
      </ul>
    </Section>
  )
}

function Habits({ stats }: { stats: WatchStats }) {
  const lines = habitLines(stats, userLocale)
  return (
    <Section id="stats-habits" title="Habits">
      <dl className={s.habits}>
        {lines.map((line) => (
          <div key={line.label} className={s.habit}>
            <dt>{line.label}</dt>
            <dd>
              <span className="num">{line.value}</span>
              {line.detail && <span className={`${s.habitDetail} num`}>{line.detail}</span>}
            </dd>
          </div>
        ))}
      </dl>
    </Section>
  )
}

const hours = (minutes: number) => `${(minutes / 60).toLocaleString(userLocale, { maximumFractionDigits: minutes < 600 ? 1 : 0 })}h`

function axisLabel(start: number, granularity: Granularity, locale?: string): string {
  const d = new Date(start)
  if (granularity === 'year') return String(d.getFullYear())
  if (granularity === 'month') return new Intl.DateTimeFormat(locale, { month: 'short' }).format(d)
  return new Intl.DateTimeFormat(locale, { month: 'short', day: 'numeric' }).format(d)
}

function longLabel(start: number, granularity: Granularity, locale?: string): string {
  const d = new Date(start)
  if (granularity === 'year') return String(d.getFullYear())
  if (granularity === 'month') return new Intl.DateTimeFormat(locale, { month: 'long', year: 'numeric' }).format(d)
  return `Week of ${new Intl.DateTimeFormat(locale, { month: 'long', day: 'numeric' }).format(d)}`
}
