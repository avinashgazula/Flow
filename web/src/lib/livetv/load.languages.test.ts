import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { LanguageTable } from './languages'
import { testFetch, testProvider } from './testProvider'

// A playlist that doesn't say its languages, so its iptv-org-looking ids (sport.hd) need the table, which is slow to come.
let release: (table: LanguageTable | undefined) => void = () => {}
const lookups = vi.fn(() => new Promise<LanguageTable | undefined>((resolve) => (release = resolve)))
vi.mock('./languages', async (original) => ({ ...(await original<typeof import('./languages')>()), loadLanguageTable: lookups }))
beforeEach(() => void vi.stubGlobal('fetch', vi.fn(testFetch())))

describe('languages from iptv-org arrive on their own time', () => {
  it('publishes the channels and the guide without waiting, then names the channels when the list comes', async () => {
    const { liveState, loadLiveTV } = await import('./load')
    await loadLiveTV([testProvider], { refreshHours: 12, force: true })
    expect(lookups).toHaveBeenCalledTimes(1)
    const before = liveState()
    expect(before).toMatchObject({ status: 'ready', refreshing: false })
    expect(before.loadedAt).toBeDefined()
    expect(before.channels.find((c) => c.epgID === 'sport.hd')?.languages).toBeUndefined()

    release({ 'sport.hd': ['Spanish'] })
    await vi.waitFor(() => expect(liveState().channels.find((c) => c.epgID === 'sport.hd')?.languages).toEqual(['Spanish']))
    // The guide is the one already published.
    expect(liveState().epg).toBe(before.epg)
  })

  it('drops languages that come after a newer load replaced the list', async () => {
    const { liveState, loadLiveTV } = await import('./load')
    await loadLiveTV([testProvider], { refreshHours: 12, force: true })
    const stale = release
    await loadLiveTV([testProvider], { refreshHours: 12, force: true })
    stale({ 'sport.hd': ['Klingon'] })
    await new Promise((r) => setTimeout(r, 20))
    expect(liveState().channels.find((c) => c.epgID === 'sport.hd')?.languages).toBeUndefined()
  })
})

describe('a playlist that says its languages', () => {
  it('never asks iptv-org', async () => {
    const { needsTable } = await vi.importActual<typeof import('./languages')>('./languages')
    const { parseM3U } = await import('./m3u')
    const text = await (await testFetch('English')(testProvider.url)).text()
    expect(needsTable(parseM3U(text, 'p').channels)).toBe(false)
  })
})
