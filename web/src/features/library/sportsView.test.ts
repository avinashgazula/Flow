import { describe, expect, it } from 'vitest'
import type { SportsEvent } from '../../lib/sports/types'
import { actionLabel, board, dayName, gameActions, isUnderWay, scoreHidden, whenLines } from './sportsView'

const upcoming: SportsEvent = { id: '1', title: 'Harbour City vs Eastvale Athletic', league: 'Premier Division', date: new Date(2026, 9, 31, 20, 0).getTime() }
const final: SportsEvent = { ...upcoming, id: '2', homeScore: 3, awayScore: 1 }

describe('what a game does when tapped', () => {
  it('plays the best channel on tap by default, and the list is the other control', () => {
    expect(gameActions(upcoming, { chooseChannelOnTap: false, scoreHidden: false })).toEqual({ tap: 'play', other: 'list' })
  })

  it('reverses with Choose Channel on Tap', () => {
    expect(gameActions(upcoming, { chooseChannelOnTap: true, scoreHidden: false })).toEqual({ tap: 'list', other: 'play' })
  })

  it('uncovers a hidden score on a finished game, and has nothing to watch otherwise', () => {
    expect(gameActions(final, { chooseChannelOnTap: false, scoreHidden: true })).toEqual({ tap: 'reveal', other: 'none' })
    expect(gameActions(final, { chooseChannelOnTap: true, scoreHidden: false })).toEqual({ tap: 'none', other: 'none' })
  })
})

describe('hiding scores', () => {
  it('covers a finished game’s score only when spoilers are off and it has not been uncovered', () => {
    expect(scoreHidden(final, true, new Set())).toBe(false)
    expect(scoreHidden(final, false, new Set())).toBe(true)
    expect(scoreHidden(final, false, new Set(['2']))).toBe(false)
    expect(scoreHidden(upcoming, false, new Set())).toBe(false)
  })
})

describe('the words', () => {
  const now = new Date(2026, 9, 31, 12, 0).getTime()
  const at = (day: number, h = 15) => new Date(2026, 9, day, h, 0).getTime()

  it('says the day as someone would', () => {
    expect(dayName(at(31, 23), now)).toBe('Today')
    expect(dayName(at(32, 0), now)).toBe('Tomorrow')
    expect(dayName(at(30, 23), now)).toBe('Yesterday')
    expect(dayName(at(25), now, 'en-US')).toBe('Sun, Oct 25')
  })

  it('says when a game is, and no time once it is on or over', () => {
    expect(whenLines(upcoming, now, 'en-US')).toEqual(['Today', expect.stringMatching(/^8:00\sPM$/)])
    expect(whenLines(upcoming, upcoming.date! + 1)).toEqual(['On Now'])
    expect(whenLines(final, now)).toEqual(['Today'])
    expect(whenLines({ id: '3', title: 'x' }, now)).toEqual(['Date to come'])
  })

  it('calls a game under way from kick-off until its score is in or it must be over', () => {
    expect(isUnderWay(upcoming, upcoming.date! - 1)).toBe(false)
    expect(isUnderWay(upcoming, upcoming.date!)).toBe(true)
    expect(isUnderWay(upcoming, upcoming.date! + 3 * 3_600_000)).toBe(false)
    expect(isUnderWay(final, final.date!)).toBe(false)
  })

  it('makes one list of every team’s games, each once', () => {
    const game = (id: string, day: number, score?: number): SportsEvent => ({ id, title: id, date: at(day), homeScore: score, awayScore: score })
    const games = board([game('later', 29), game('derby', 25), game('derby', 25), game('late', 23), { id: 'undated', title: '' }], [game('old', 21, 1), game('late', 23, 2)])
    expect(games.map((g) => g.id)).toEqual(['derby', 'later', 'undated', 'late', 'old'])
  })

  it('names each action for a screen reader', () => {
    expect(actionLabel('list', upcoming)).toBe('Choose a channel for Harbour City vs Eastvale Athletic')
    expect(actionLabel('play', upcoming)).toBe('Watch Harbour City vs Eastvale Athletic on the best channel')
    expect(actionLabel('reveal', final)).toBe('Show the score of Harbour City vs Eastvale Athletic')
    expect(actionLabel('none', { id: '4', title: '' })).toBe('this game')
  })
})
