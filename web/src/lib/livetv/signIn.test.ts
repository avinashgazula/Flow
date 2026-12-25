import { describe, expect, it } from 'vitest'
import { fetchPlanned } from './net'
import { signedLike, splitSignIn, withSignIn } from './signIn'

const playlist = 'https://tv.example.com/tv.m3u'
const login = { username: 'me', password: 'p@ss:w/1' }
const signed = 'https://me:p%40ss%3Aw%2F1@tv.example.com'

describe('a playlist behind a password', () => {
  it('tells its own server and nobody else', () => {
    expect(withSignIn(playlist, playlist, login)).toBe(`${signed}/tv.m3u`)
    expect(withSignIn('https://tv.example.com:9443/b.ts', playlist, login)).toBe(`${signed}:9443/b.ts`)
    for (const other of ['https://cdn.example.net/c.m3u8', 'http://tv.example.com/d.m3u8', 'https://x:y@tv.example.com/e.m3u8']) expect(withSignIn(other, playlist, login)).toBe(other)
    expect(withSignIn(playlist, playlist, {})).toBe(playlist)
  })

  it('reads a login pasted in the address, and signs the pieces of a stream', () => {
    expect(splitSignIn(`${signed}/tv.m3u`)).toMatchObject({ url: playlist, login })
    expect(splitSignIn(playlist)).toEqual({ url: playlist })
    expect(signedLike(`${signed}/a.m3u8`, 'https://tv.example.com/seg0.ts')).toBe(`${signed}/seg0.ts`)
    expect(signedLike(`${signed}/a.m3u8`, 'https://cdn.example.net/seg0.ts')).toBe('https://cdn.example.net/seg0.ts')
  })

  it('sends the server a header, and the proxy the whole address', async () => {
    const asked: { url: string; auth: string | null }[] = []
    const fetchImpl = (async (url: string, init: RequestInit) => {
      asked.push({ url, auth: new Headers(init.headers).get('Authorization') })
      if (asked.length === 1) throw new TypeError('blocked')
      return new Response('ok')
    }) as unknown as typeof fetch
    const proxy = `https://proxy.example.com/?url=${encodeURIComponent(`${signed}/tv.m3u`)}`
    await fetchPlanned(`${signed}/tv.m3u`, { attempts: [{ url: `${signed}/tv.m3u`, viaProxy: false }, { url: proxy, viaProxy: true }] }, { fetchImpl })
    expect(asked).toEqual([{ url: playlist, auth: `Basic ${btoa('me:p@ss:w/1')}` }, { url: proxy, auth: null }])
  })

  it('says it is the username or password when the provider refuses through the proxy', async () => {
    const fetchImpl = (async () => new Response('The file’s host (tv.example.com) answered 401.', { status: 401 })) as unknown as typeof fetch
    await expect(fetchPlanned(playlist, { attempts: [{ url: 'https://proxy.example.com/', viaProxy: true }] }, { fetchImpl })).rejects.toThrow('Check the username and password')
  })
})
