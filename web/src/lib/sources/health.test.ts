import { afterEach, describe, expect, it } from 'vitest'
import { forgetHealth, healthOf, healthText, noteHealth } from './health'

afterEach(forgetHealth)

describe('how a source answered', () => {
  it('says how long an answer took, and nothing before one', () => {
    expect(healthText(healthOf('jellyfin'))).toBeUndefined()
    noteHealth('jellyfin', { tookMs: 840 })
    expect(healthText(healthOf('jellyfin'))).toBe('Answered in 0.8 s')
    expect(healthText({ tookMs: 12 })).toBe('Answered in 0.1 s')
    expect(healthText({ tookMs: 14_200 })).toBe('Answered in 14 s')
  })

  it('says what went wrong until the source answers again', () => {
    noteHealth('addon', { tookMs: 15_000, error: 'Didn’t answer in time.' })
    expect(healthText(healthOf('addon'))).toBe('Didn’t answer in time.')
    noteHealth('addon', { tookMs: 1_000 })
    expect(healthText(healthOf('addon'))).toBe('Answered in 1.0 s')
  })
})
