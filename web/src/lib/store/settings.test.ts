import { afterEach, describe, expect, it, vi } from 'vitest'
import { leaveOldSampleData, settingsStore, type Settings } from './settings'

/* Marquee's old sample data: a browser that was left on it has to come back to its own things. */

const held = (values: Partial<Settings> & { demo?: boolean }) => settingsStore.set(values as Partial<Settings>)

afterEach(() => vi.unstubAllGlobals())

describe('a browser left on the old sample data', () => {
  it('goes back to its own catalogue with a key, and to the welcome screen without one', () => {
    held({ demo: true, tmdbKey: 'k', onboarded: true })
    leaveOldSampleData()
    expect(settingsStore.get()).toMatchObject({ tmdbKey: 'k', onboarded: true, demo: undefined })
    held({ demo: true, tmdbKey: '', onboarded: true })
    leaveOldSampleData()
    expect(settingsStore.get().onboarded).toBe(false)
  })

  it('forgets the made-up clubs and channels and keeps the viewer’s own', () => {
    const club = (id: string) => ({ id, name: id, league: '', sport: 'Soccer', country: '' })
    const { liveTV, sports } = settingsStore.get()
    held({ demo: true, sports: { ...sports, followedTeams: [club('910001'), club('133604')] } as never, liveTV: { ...liveTV, favouriteChannelIDs: ['demo-iptv:a:0', 'mine:b:1'], recentChannelIDs: ['demo-iptv:a:0'] } })
    leaveOldSampleData()
    expect(settingsStore.get().sports!.followedTeams.map((t) => t.id)).toEqual(['133604'])
    expect(settingsStore.get().liveTV).toMatchObject({ favouriteChannelIDs: ['mine:b:1'], recentChannelIDs: [] })
  })

  it('removes the sample library from the browser and leaves the real one', () => {
    const kept: Record<string, unknown> = { 'flow.sample.library.v1': 'x', 'flow.library.v1': 'y' }
    Object.defineProperty(kept, 'removeItem', { value: (key: string) => delete kept[key], enumerable: false })
    vi.stubGlobal('localStorage', kept)
    leaveOldSampleData()
    expect(Object.keys(kept)).toEqual(['flow.library.v1'])
  })
})

describe('a browser that never used it', () => {
  it('is left alone', () => {
    held({ demo: undefined, tmdbKey: '', onboarded: true })
    const before = settingsStore.get()
    leaveOldSampleData()
    expect(settingsStore.get()).toBe(before)
  })
})
