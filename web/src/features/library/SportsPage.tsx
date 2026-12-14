import { useQuery, useQueries } from '@tanstack/react-query'
import { useRouter } from '@tanstack/react-router'
import { lazy, Suspense, useEffect, useState, type ReactNode } from 'react'
import { Icon } from '../../components/Icon'
import { scope } from '../../lib/queries'
import { followTeam, unfollowTeam, useFollowedTeams, useSportsSettings } from '../../lib/sports/settings'
import { sports } from '../../lib/sports/client'
import { isFinished, type SportsEvent, type SportsTeam } from '../../lib/sports/types'
import { userLocale } from '../../lib/time'
import { PageHead } from '../explore/PageHead'
import { actionLabel, board, gameActions, isUnderWay, scoreHidden, whenLines, type GameAction } from './sportsView'
import s from './SportsPage.module.css'

/* Sports, as the apps': the followed teams' games in one list from TheSportsDB, what's on and coming, then results. Tapping a
   game opens the matching Live TV channel (the best match, or a list to choose from, as Settings → Live TV says);
   scores can stay covered until you ask. The lookups are lib/sports; the Live TV matching loads on first use. */

/** SportsError's own sentence says what to do next; anything else gets a general one. */
const errorText = (error: unknown) => (error instanceof Error && error.message ? error.message : 'Something went wrong. Try again.')

const GameChannels = lazy(() => import('./GameChannels'))

const fixtureOptions = (teamID: string, kind: 'next' | 'last', apiKey: string) => ({
  // Under the catalogue's identity like every query, so sample data never shows beside real fixtures.
  queryKey: [...scope(), 'sports', apiKey, teamID, kind] as const,
  queryFn: ({ signal }: { signal: AbortSignal }) => (kind === 'next' ? sports.nextEvents(teamID, signal) : sports.lastEvents(teamID, signal)),
  staleTime: 5 * 60_000,
})

export default function SportsPage({ back }: { back: ReactNode }) {
  const teams = useFollowedTeams()
  const prefs = useSportsSettings()
  const router = useRouter()
  const [finding, setFinding] = useState(false)
  const [revealed, setRevealed] = useState<ReadonlySet<string>>(new Set())
  const [listed, setListed] = useState<string>()
  const [note, setNote] = useState<string>()

  const next = useQueries({ queries: teams.map((t) => fixtureOptions(t.id, 'next', prefs.apiKey)) })
  const last = useQueries({ queries: teams.map((t) => fixtureOptions(t.id, 'last', prefs.apiKey)) })

  const act = async (action: GameAction, event: SportsEvent) => {
    if (action === 'reveal') setRevealed((r) => new Set(r).add(event.id))
    else if (action === 'list') {
      setNote(undefined)
      setListed((id) => (id === event.id ? undefined : event.id))
    } else if (action === 'play') {
      setNote(`Looking for a channel for ${event.title || 'this game'}…`)
      const { bestChannel } = await import('./GameChannels')
      const found = await bestChannel(event)
      if (found.status === 'found') {
        setNote(undefined)
        void router.navigate({ to: '/live', search: { play: found.id } })
      } else if (found.status === 'none-configured') setNote('Add an IPTV provider in Settings → Live TV to watch games.')
      else setNote(`No channel found for ${event.title || 'this game'}.`)
    }
  }

  const upcoming = next.flatMap((q) => (q.data ?? []).slice(0, 5))
  const results = last.flatMap((q) => (q.data ?? []).slice(0, 3))
  const games = board(upcoming, results)
  const firstResult = games.find(isFinished)?.id
  const loading = [...next, ...last].some((q) => q.isPending && q.fetchStatus !== 'idle')
  const missing = teams.filter((_, i) => next[i]?.isError && last[i]?.isError)
  const now = Date.now()

  return (
    <div className={s.page}>
      <PageHead title="Sports" back={back}>
        <button type="button" className="btn btn-secondary btn-circle" aria-label={finding ? 'Close Teams' : 'Teams'} aria-expanded={finding} aria-controls="find-team" onClick={() => setFinding((x) => !x)}>
          <Icon name={finding ? 'close' : 'plus'} size={18} strokeWidth={2.4} />
        </button>
      </PageHead>
      {finding && <FindTeam />}
      {teams.length === 0 && !finding && (
        <button type="button" className="btn btn-primary" onClick={() => setFinding(true)}>
          Follow a Team
        </button>
      )}
      <p className={`${s.note} muted`} role="status">
        {note}
      </p>
      {games.length > 0 && (
        <ul className={s.games}>
          {games.map((g) => (
            <Game key={g.id} event={g} now={now} gap={g.id === firstResult && g !== games[0]} prefs={prefs} revealed={revealed} listed={listed === g.id} onAct={act} />
          ))}
        </ul>
      )}
      {missing.length > 0 ? (
        <p className="muted" role="alert">
          Couldn’t load {new Intl.ListFormat(userLocale, { type: 'conjunction' }).format(missing.map((t) => t.name))}.{' '}
          <button type="button" className={s.retry} onClick={() => [...next, ...last].filter((q) => q.isError).forEach((q) => void q.refetch())}>
            Try again
          </button>
        </p>
      ) : (
        teams.length > 0 && games.length === 0 && <p className="muted">{loading ? 'Loading…' : 'No games listed at the moment.'}</p>
      )}
    </div>
  )
}

function Game({ event, now, gap, prefs, revealed, listed, onAct }: { event: SportsEvent; now: number; gap: boolean; prefs: ReturnType<typeof useSportsSettings>; revealed: ReadonlySet<string>; listed: boolean; onAct: (a: GameAction, e: SportsEvent) => void }) {
  const hidden = scoreHidden(event, prefs.showScoreSpoilers, revealed)
  const { tap, other } = gameActions(event, { chooseChannelOnTap: prefs.chooseChannelOnTap, scoreHidden: hidden })
  const live = isUnderWay(event, now)
  const when = whenLines(event, now, userLocale)
  const score = isFinished(event) ? (hidden ? 'score hidden' : `${event.homeScore} to ${event.awayScore}`) : undefined
  const side = (name: string, mine?: number, theirs?: number) => (
    <span className={s.side} data-lost={(!hidden && (mine ?? 0) < (theirs ?? 0)) || undefined}>
      <span className={s.name}>{name}</span>
      {mine !== undefined && !hidden && <span className="num">{mine}</span>}
    </span>
  )
  return (
    <li data-gap={gap || undefined}>
      <div className={s.gameRow}>
        <button type="button" className={s.game} disabled={tap === 'none'} onClick={() => onAct(tap, event)} aria-label={[actionLabel(tap, event), ...when, score].filter(Boolean).join(', ')} aria-expanded={tap === 'list' ? listed : undefined}>
          <span className={s.when} data-live={live || undefined}>
            {when.map((line) => (
              <span key={line}>{line}</span>
            ))}
          </span>
          <span className={s.sides}>
            {event.homeTeam && event.awayTeam ? (
              <>
                {side(event.homeTeam, event.homeScore, event.awayScore)}
                {side(event.awayTeam, event.awayScore, event.homeScore)}
              </>
            ) : (
              <span className={s.name}>{event.title}</span>
            )}
          </span>
          {hidden && <span className={s.show}>Show Score</span>}
        </button>
        {/* The apps' press and hold. A guide reaches only a day or so ahead, so a later game has no channels to choose from. */}
        {other !== 'none' && event.date !== undefined && event.date - now < 24 * 3_600_000 && (
          <button type="button" className={`btn btn-quiet btn-compact ${s.other}`} onClick={() => onAct(other, event)} aria-label={actionLabel(other, event)} aria-expanded={other === 'list' ? listed : undefined}>
            {other === 'list' ? 'Channels' : 'Watch'}
          </button>
        )}
      </div>
      {listed && (
        <Suspense fallback={<p className={`${s.channelsNote} muted`}>Loading channels…</p>}>
          <GameChannels event={event} />
        </Suspense>
      )}
    </li>
  )
}

/** The teams you follow, and a search for more. Pressing one follows or unfollows it. Beside the games, not over them. */
function FindTeam() {
  const followed = useFollowedTeams()
  const prefs = useSportsSettings()
  // Listed before a search. One that is unfollowed stays until this closes, so a slip can be undone.
  const [known, setKnown] = useState(followed)
  const toggle = (team: SportsTeam, following: boolean) => {
    if (following) return unfollowTeam(team.id)
    followTeam(team)
    setKnown((k) => (k.some((t) => t.id === team.id) ? k : [...k, team]))
  }
  const [text, setText] = useState('')
  const [query, setQuery] = useState('')
  // Three letters before a search, and a pause after the last keystroke: the free key is rate-limited.
  useEffect(() => {
    const timer = setTimeout(() => setQuery(text.trim().length >= 3 ? text.trim() : ''), 400)
    return () => clearTimeout(timer)
  }, [text])
  const found = useQuery({ queryKey: [...scope(), 'sports', prefs.apiKey, 'search', query], queryFn: ({ signal }) => sports.searchTeams(query, signal), enabled: query !== '', staleTime: 10 * 60_000 })

  return (
    <div id="find-team" className={s.find}>
      <label className={s.findField}>
        <span className="sr-only">Team name</span>
        <Icon name="search" size={16} strokeWidth={2.4} />
        <input type="text" role="searchbox" className={s.findInput} enterKeyHint="search" value={text} onChange={(e) => setText(e.target.value)} placeholder="Team name" autoComplete="off" spellCheck={false} autoFocus />
      </label>
      <div role="status" className={s.findState}>
        {text.trim().length > 0 && text.trim().length < 3 ? 'Type at least three letters.' : found.isFetching ? 'Searching…' : found.isError ? errorText(found.error) : query && found.data?.length === 0 ? `No teams called “${query}”.` : ''}
      </div>
      <ul className={s.found}>
        {(text.trim() ? (found.data ?? []) : known).map((team) => {
          const following = followed.some((t) => t.id === team.id)
          return (
            <li key={team.id}>
              <button type="button" className={s.foundRow} aria-pressed={following} aria-label={team.name} onClick={() => toggle(team, following)}>
                <span className={s.sides}>
                  <span className={s.name}>{team.name}</span>
                  <span className={s.foundMeta}>{team.league ?? team.sport}</span>
                </span>
                {following && <Icon name="check" size={18} strokeWidth={2.6} />}
              </button>
            </li>
          )
        })}
      </ul>
    </div>
  )
}
