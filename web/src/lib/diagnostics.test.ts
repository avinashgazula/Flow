import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const sent: unknown[] = []
let answer: () => Promise<boolean> = () => Promise.resolve(true)
vi.mock('./account/engine', () => ({ sendDiagnostics: (report: unknown) => (sent.push(report), answer()) }))

const { code, deviceOf, event, flush, maxQueued, record } = await import('./diagnostics')
const { settingsStore } = await import('./store/settings')

const queued = () => JSON.parse(localStorage.getItem('flow.diagnostics.events') ?? '[]') as unknown[]

beforeEach(() => {
  const kept = new Map<string, string>()
  vi.stubGlobal('localStorage', { getItem: (k: string) => kept.get(k) ?? null, setItem: (k: string, v: string) => void kept.set(k, v), removeItem: (k: string) => void kept.delete(k) })
  vi.stubGlobal('navigator', { userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5 Mobile/15E148 Safari/604.1', maxTouchPoints: 5 })
  vi.useFakeTimers()
  sent.length = 0
  answer = () => Promise.resolve(true)
  settingsStore.set({ shareDiagnostics: true, demo: false })
})
afterEach(() => {
  settingsStore.set({ shareDiagnostics: false })
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

describe('diagnostics', () => {
  it('keeps and sends nothing until it is turned on, and nothing from sample data', async () => {
    for (const off of [{ shareDiagnostics: false }, { shareDiagnostics: undefined }, { shareDiagnostics: true, demo: true }]) {
      settingsStore.set(off)
      record(event('play.start'))
      await flush()
      expect(queued()).toEqual([])
    }
    expect(sent).toEqual([])
  })

  it('sends what happened with the kind of device, and forgets it once it is taken', async () => {
    record(event('play.start', { ms: 1234.56789, mbps: undefined, worst: Number.NaN }, { engine: 'remux', link: undefined }))
    expect(queued()).toHaveLength(1)
    await flush()
    expect(sent).toMatchObject([{ v: 1, platform: 'web', device: 'iPhone', os: '26.5 Safari 26.5', events: [{ k: 'play.start', s: 'player', n: { ms: 1234.568 }, x: { engine: 'remux' } }] }])
    expect(JSON.stringify(sent)).not.toContain('AppleWebKit')
    expect(queued()).toEqual([])
  })

  it('keeps what could not be sent for another time, up to a limit', async () => {
    answer = () => Promise.reject(new TypeError('Load failed'))
    record(event('play.fail'))
    await flush()
    expect(queued()).toHaveLength(1)
    answer = () => Promise.resolve(false)
    await flush()
    expect(queued()).toHaveLength(1)
    for (let i = 0; i < maxQueued + 20; i++) record(event('play.stall', { ms: i }))
    expect(queued()).toHaveLength(maxQueued)
  })

  it('has no room for an address or a sentence', () => {
    expect(code('https://host.example/file?token=abc')).toBe('withheld')
    expect(code('me@example.com')).toBe('withheld')
    expect(code(`Couldn’t open “Film” ${'x'.repeat(90)}`).length).toBeLessThanOrEqual(48)
  })

  it('names the device, not the browser’s own description of itself', () => {
    expect(deviceOf('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/27.0 Safari/605.1.15', 5).device).toBe('iPad')
    expect(deviceOf('Mozilla/5.0 (iPhone; CPU iPhone OS 27_0 like Mac OS X) CriOS/140.0 Mobile', 5)).toEqual({ device: 'iPhone', os: '27.0 Chrome 140.0' })
    expect(deviceOf('Mozilla/5.0 (Linux; Android 16; Pixel 9) Chrome/143.0 Mobile Safari/537.36').device).toBe('Android')
  })
})
