import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { retryAfter, type LiveCache } from './cache'
import { nowAndNext } from './epg'
import type { IPTVProviderConfig } from './types'

// Two made-up providers, one of which can be down, and a store that outlives a reload of the page.
const kept = new Map<string, unknown>()
vi.mock('idb-keyval', () => ({
  get: async (key: string) => structuredClone(kept.get(key)),
  set: async (key: string, value: unknown) => void kept.set(key, structuredClone(value)),
  del: async (key: string) => void kept.delete(key),
}))

const provider = (id: string): IPTVProviderConfig => ({ id, name: id, kind: 'm3u', url: `https://${id}.test/list.m3u`, enabled: true, useForVOD: false })
const both = [provider('one'), provider('two')]
const down = new Set<string>()
let asked: string[] = []
const time = (ms: number) => `${new Date(ms).toISOString().replace(/\D/g, '').slice(0, 14)} +0000`
const answer = async (input: unknown): Promise<Response> => {
  const url = new URL(String(input instanceof Request ? input.url : input))
  const id = url.hostname.split('.')[0]!
  asked.push(id + url.pathname)
  if (down.has(id) || down.has(id + url.pathname)) return new Response('busy', { status: 503 })
  if (url.pathname === '/list.m3u') return new Response(`#EXTM3U x-tvg-url="https://${id}.test/guide.xml"\n#EXTINF:-1 tvg-id="${id}.a" tvg-language="English",${id} A\nhttps://files.test/${id}.m3u8`)
  const now = Date.now()
  return new Response(`<?xml version="1.0"?><tv><channel id="${id}.a"><display-name>A</display-name></channel><programme start="${time(now - 1_800_000)}" stop="${time(now + 90_000_000)}" channel="${id}.a"><title>On ${id}</title></programme></tv>`)
}

/** The page opened anew: nothing in memory, only what was kept. */
const open = async () => {
  vi.resetModules()
  return import('./load')
}
const names = (live: Awaited<ReturnType<typeof open>>) => live.liveState().channels.map((c) => c.name)
const saved = () => [...kept.entries()].find(([key]) => key.startsWith('flow.livetv.v2.'))?.[1] as LiveCache | undefined

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'], now: new Date('2030-01-01T12:00:00Z') })
  vi.stubGlobal('fetch', vi.fn(answer))
  kept.clear()
  down.clear()
  asked = []
})
afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

describe('one provider is down while the other answers', () => {
  it('is asked again by itself after a few minutes, not after half a day', async () => {
    down.add('two')
    let live = await open()
    await live.loadLiveTV(both, { refreshHours: 12 })
    expect(names(live)).toEqual(['one A'])
    expect(live.liveState().error).toBeDefined()
    expect(saved()?.missing?.ids).toEqual(['two'])

    // Straight away it is left alone, on the same page and on a new one.
    down.clear()
    asked = []
    await live.loadLiveTV(both, { refreshHours: 12 })
    live = await open()
    await live.loadLiveTV(both, { refreshHours: 12 })
    expect(asked).toEqual([])

    vi.setSystemTime(Date.now() + retryAfter + 1)
    const at = live.liveState().loadedAt
    await live.loadLiveTV(both, { refreshHours: 12 })
    expect(names(live)).toEqual(['one A', 'two A'])
    expect(asked.filter((a) => a.startsWith('one'))).toEqual([])
    expect(live.liveState()).toMatchObject({ error: undefined, missing: undefined, loadedAt: at })
    for (const id of ['one', 'two']) expect(nowAndNext(live.liveState().epg, `${id}.a`).now?.title).toBe(`On ${id}`)
    expect(saved()?.missing).toBeUndefined()
  })

  it('keeps the channels and guide it had', async () => {
    const live = await open()
    await live.loadLiveTV(both, { refreshHours: 12 })
    vi.setSystemTime(Date.now() + 13 * 3_600_000)
    down.add('two')
    await live.loadLiveTV(both, { refreshHours: 12 })
    expect(names(live)).toEqual(['one A', 'two A'])
    expect(nowAndNext(live.liveState().epg, 'two.a').now?.title).toBe('On two')
    expect(saved()?.channels.map((c) => c.name)).toEqual(['one A', 'two A'])
    expect(saved()?.missing?.ids).toEqual(['two'])
  })

  it('keeps one guide when only that guide fails', async () => {
    const live = await open()
    await live.loadLiveTV(both, { refreshHours: 12 })
    down.add('two/guide.xml')
    await live.refreshLiveTV(both, 12)
    expect(live.liveState().guideError).toBeDefined()
    for (const id of ['one', 'two']) expect(nowAndNext(live.liveState().epg, `${id}.a`).now?.title).toBe(`On ${id}`)
  })

  it('still asks everyone once the refresh time has passed', async () => {
    down.add('two')
    const live = await open()
    await live.loadLiveTV(both, { refreshHours: 12 })
    vi.setSystemTime(Date.now() + 13 * 3_600_000)
    asked = []
    await live.loadLiveTV(both, { refreshHours: 12 })
    expect(asked).toContain('one/list.m3u')
    expect(asked).toContain('two/list.m3u')
  })

  it('forgets the channels of a provider that was taken out', async () => {
    const live = await open()
    await live.loadLiveTV(both, { refreshHours: 12 })
    await live.loadLiveTV([both[0]!], { refreshHours: 12 })
    expect(names(live)).toEqual(['one A'])
  })
})
