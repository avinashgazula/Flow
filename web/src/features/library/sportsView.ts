import type { SportsEvent } from '../../lib/sports/types'
import { isFinished } from '../../lib/sports/types'

/* What Sports does with a game, apart from the page so it is tested. */

export type GameAction = 'list' | 'play' | 'reveal' | 'none'

/** What tapping a game does, and what the other control beside it does. As the apps: tapping opens the channel list
 *  when "Choose Channel on Tap" is on and plays the best match when it is off, and the other control (a press and hold
 *  in the apps) does the reverse. A finished game has nothing to watch, so tapping it uncovers a hidden score and does
 *  nothing else. */
export function gameActions(event: SportsEvent, opts: { chooseChannelOnTap: boolean; scoreHidden: boolean }): { tap: GameAction; other: GameAction } {
  if (isFinished(event)) return { tap: opts.scoreHidden ? 'reveal' : 'none', other: 'none' }
  return opts.chooseChannelOnTap ? { tap: 'list', other: 'play' } : { tap: 'play', other: 'list' }
}

/** Whether a score is covered: the setting is off and this game's has not been uncovered. */
export const scoreHidden = (event: SportsEvent, showScoreSpoilers: boolean, revealed: ReadonlySet<string>) => !showScoreSpoilers && isFinished(event) && !revealed.has(event.id)

const hour = 3_600_000

/** Kicked off within the last two and a half hours and no score in yet (FlowKit's SportsEvent.isUnderWay): the service
 *  doesn't say when a game is being played. */
export const isUnderWay = (e: SportsEvent, now: number) => !isFinished(e) && e.date !== undefined && e.date <= now && now < e.date + 2.5 * hour

/** "Today", "Tomorrow", "Yesterday", else "Sun, Dec 20", by the viewer's own calendar. */
export function dayName(date: number, now: number, locale?: string): string {
  const day = (ms: number) => new Date(ms).setHours(0, 0, 0, 0)
  // Rounded, as a day when the clocks change is an hour short or long.
  const days = Math.round((day(date) - day(now)) / (24 * hour))
  if (days === 0) return 'Today'
  if (days === 1) return 'Tomorrow'
  if (days === -1) return 'Yesterday'
  return new Intl.DateTimeFormat(locale, { weekday: 'short', month: 'short', day: 'numeric' }).format(date)
}

/** When a game is: "On Now", the day and the time of one to come, or the day alone once it is over. */
export function whenLines(e: SportsEvent, now: number, locale?: string): string[] {
  if (isUnderWay(e, now)) return ['On Now']
  if (e.date === undefined) return ['Date to come']
  const day = dayName(e.date, now, locale)
  return isFinished(e) ? [day] : [day, new Intl.DateTimeFormat(locale, { hour: 'numeric', minute: '2-digit' }).format(e.date)]
}

/** Every followed team's games as one list (FlowKit's SportsEvent.board): on and to come, soonest first, then results,
 *  latest first. A game between two followed teams is one game, and one with a score is a result wherever it came from. */
export function board(upcoming: readonly SportsEvent[], results: readonly SportsEvent[]): SportsEvent[] {
  const games = new Map<string, SportsEvent>()
  for (const g of [...upcoming, ...results]) {
    const had = games.get(g.id)
    if (!had || !isFinished(had)) games.set(g.id, g)
  }
  const at = (g: SportsEvent) => g.date ?? Number.MAX_SAFE_INTEGER
  const all = [...games.values()]
  return [...all.filter((g) => !isFinished(g)).sort((a, b) => at(a) - at(b)), ...all.filter(isFinished).sort((a, b) => at(b) - at(a))]
}

/** The words for what a game's controls do, for a screen reader and a tooltip. */
export function actionLabel(action: GameAction, event: SportsEvent): string {
  const game = event.title || 'this game'
  switch (action) {
    case 'list':
      return `Choose a channel for ${game}`
    case 'play':
      return `Watch ${game} on the best channel`
    case 'reveal':
      return `Show the score of ${game}`
    default:
      return game
  }
}
