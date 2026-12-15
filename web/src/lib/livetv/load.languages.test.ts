import { describe, expect, it, vi } from 'vitest'
import type { LanguageTable } from './languages'

// The sample playlist without its languages, so its iptv-org-looking ids (sport.hd) need the table, which is slow to come.
let release: (table: LanguageTable | undefined) => void = () => {}
const lookups = vi.fn(() => new Promise<LanguageTable | undefined>((resolve) => (release = resolve)))
vi.mock('./languages', async (original) => ({ ...(await original<typeof import('./languages')>()), loadLanguageTable: lookups }))
vi.mock('./demo', async (original) => {
  const demo = await original<typeof import('./demo')>()
  return { ...demo, demoPlaylist: () => demo.demoPlaylist().replaceAll(' tvg-language="English"', '') }
})

describe('languages from iptv-org arrive on their own time', () => {
  it('publishes the channels and the guide without waiting, then names the channels when the list comes', async () => {
    const { liveState, loadLiveTV } = await import('./load')
    const { demoProvider } = await import('./demo')
    await loadLiveTV([demoProvider], { refreshHours: 12, force: true })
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
    const { demoProvider } = await import('./demo')
    await loadLiveTV([demoProvider], { refreshHours: 12, force: true })
    const stale = release
    await loadLiveTV([demoProvider], { refreshHours: 12, force: true })
    stale({ 'sport.hd': ['Klingon'] })
    await new Promise((r) => setTimeout(r, 20))
    expect(liveState().channels.find((c) => c.epgID === 'sport.hd')?.languages).toBeUndefined()
  })
})

describe('the sample says its own languages', () => {
  it('never needs iptv-org, so it makes no outside requests', async () => {
    const { needsTable } = await vi.importActual<typeof import('./languages')>('./languages')
    const { parseM3U } = await import('./m3u')
    const { demoPlaylist } = await vi.importActual<typeof import('./demo')>('./demo')
    expect(needsTable(parseM3U(demoPlaylist(), 'demo').channels)).toBe(false)
  })
})
