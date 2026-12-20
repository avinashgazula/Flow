import { afterEach, expect, it, vi } from 'vitest'
import { checkConnection, checkFile } from './connection'
import { settingsStore } from '../store/settings'
import type { Source } from './types'

const proxy = 'https://proxy.example/?url={url}'
const signal = new AbortController().signal
const bytes = Uint8Array.of(69, 223, 163, 163, 66, 134, 129, 1, 66, 247, 129, 1, 66, 242, 129, 4)
const partial = (body = bytes) => new Response(body, { status: 206, headers: { 'Content-Range': 'bytes 1-16/999' } })
afterEach(() => {
  vi.unstubAllGlobals()
  vi.useRealTimers()
  settingsStore.set({ streamProxy: '' })
})

it('checks a nonzero range through the draft proxy, without saving', async () => {
  const get = vi.fn().mockResolvedValue(partial())
  vi.stubGlobal('fetch', get)
  expect((await checkConnection(proxy, signal)).ok).toBe(true)
  expect(get).toHaveBeenCalledWith(expect.stringContaining('proxy.example/?url=https%3A%2F%2Fgithub.com'), expect.objectContaining({ headers: { Range: 'bytes=1-16' }, credentials: 'omit' }))
  expect(settingsStore.get().streamProxy).toBe('')
})

it('distinguishes refused hosts, expired files and ignored ranges without echoing private data', async () => {
  const get = vi.fn()
  vi.stubGlobal('fetch', get)
  for (const [status, hops, message] of [[403, 'private 302, secret not allowed', 'redirect'], [403, 'secret not allowed', 'initial host'], [410, '', 'unavailable'], [200, '', 'seeking']] as const) {
    get.mockResolvedValueOnce(new Response('secret', { status, headers: { 'X-Flow-Proxy-Hops': hops } }))
    const result = await checkFile({ url: 'https://example.com/secret' } as Source, signal)
    expect(result.message).toContain(message)
    expect(result.message).not.toMatch(/secret|private/)
  }
})

it('uses the configured route for indirect files and checks the public signature only for the sample', async () => {
  settingsStore.set({ streamProxy: proxy })
  const get = vi.fn().mockImplementation(() => partial(new Uint8Array(16)))
  vi.stubGlobal('fetch', get)
  const url = 'https://addon.example/stremio/torz/sample/_/strem/tt123/rd/hash/0/movie.mkv'
  expect((await checkFile({ url } as Source, signal)).ok).toBe(true)
  expect(get.mock.calls[0]![0]).toBe(proxy.replace('{url}', encodeURIComponent(url)))
  expect((await checkConnection(proxy, signal)).ok).toBe(false)
})

it('times out and cancels stalled requests', async () => {
  vi.useFakeTimers()
  vi.stubGlobal('fetch', (_: string, init: RequestInit) => new Promise((_, reject) => init.signal?.addEventListener('abort', () => reject(new Error('secret')))))
  const pending = checkConnection(proxy, signal)
  await vi.advanceTimersByTimeAsync(10000)
  expect((await pending).message).toContain('timed out')
})
