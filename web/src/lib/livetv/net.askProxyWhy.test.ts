import { describe, expect, it } from 'vitest'
import { askProxyWhy } from './net'

const answering = (body: string, status: number) => (async () => new Response(body, { status })) as unknown as typeof fetch

describe('asking the stream proxy why it refused', () => {
  it('passes on a plain-text refusal', async () => {
    expect(await askProxyWhy('https://proxy.example/?url=x', { fetchImpl: answering('x.example isn’t in ALLOWED_HOSTS.', 403) })).toBe(' It said: “x.example isn’t in ALLOWED_HOSTS.”')
  })
  it('adds nothing for an HTML error page, a stream that now opens, or no answer', async () => {
    expect(await askProxyWhy('https://proxy.example/?url=x', { fetchImpl: answering('<html>Bad gateway</html>', 502) })).toBe('')
    expect(await askProxyWhy('https://proxy.example/?url=x', { fetchImpl: answering('#EXTM3U', 200) })).toBe('')
    const failing = (async () => { throw new TypeError('Failed to fetch') }) as unknown as typeof fetch
    expect(await askProxyWhy('https://proxy.example/?url=x', { fetchImpl: failing })).toBe('')
  })
})
