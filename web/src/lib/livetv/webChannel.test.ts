import { afterEach, describe, expect, it, vi } from 'vitest'
import { waysToOpen } from '../../features/livetv/LivePlayer'
import { parseW3U } from './w3u'
import type { Channel } from './types'
import { askWhatItIs, canFrame, pageOf } from './webChannel'

const channel = (streamURL: string): Channel => ({ id: 'p:|One', providerID: 'p', name: 'One', group: 'News', streamURL, hasCatchup: false, link: 'unsure' })
const answering = (type: string) => vi.fn(async () => new Response('x', { headers: { 'content-type': type } }))

afterEach(() => vi.unstubAllGlobals())

describe('a channel that is a web page', () => {
  it('is framed only when it is secure and not this site’s own', () => {
    expect(canFrame('https://tv.example.com/watch', 'https://marquee.example')).toBe(true)
    expect(canFrame('http://tv.example.com/watch', 'https://marquee.example')).toBe(false)
    expect(canFrame('https://marquee.example/watch', 'https://marquee.example')).toBe(false)
    expect(canFrame('javascript:alert(1)', 'https://marquee.example')).toBe(false)
    expect(canFrame('nonsense', 'https://marquee.example')).toBe(false)
  })

  it('is opened without a sign-in', () => {
    expect(pageOf(channel('https://me:secret@tv.example.com/watch'))).toBe('https://tv.example.com/watch')
  })
})

describe('an address that doesn’t show what it is', () => {
  it('is what its server says it is', async () => {
    for (const [type, is] of [
      ['application/vnd.apple.mpegurl', 'stream'],
      ['application/x-mpegURL; charset=utf-8', 'stream'],
      ['video/mp2t', 'stream'],
      ['text/html; charset=utf-8', 'page'],
    ] as const) {
      vi.stubGlobal('fetch', answering(type))
      expect(await askWhatItIs(channel('https://tv.example.com/live/one'), new AbortController().signal), type).toBe(is)
    }
  })

  it('is left to the player when the server won’t say', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => Promise.reject(new TypeError('Failed to fetch'))))
    expect(await askWhatItIs(channel('https://tv.example.com/live/one'), new AbortController().signal)).toBe('stream')
  })

  it('has no answer once the viewer has left', async () => {
    const left = new AbortController()
    left.abort()
    vi.stubGlobal('fetch', vi.fn(async () => Promise.reject(new DOMException('Aborted', 'AbortError'))))
    await expect(askWhatItIs(channel('https://tv.example.com/live/one'), left.signal)).rejects.toThrow()
  })
})

it('says a DASH channel is for the app', () => {
  const opened = waysToOpen('https://tv.example.com/a.mpd?x=1')
  expect(opened.ways).toEqual([])
  expect(opened.problem).toMatch(/DASH.*app/)
})

it('stops at a list nested without end', () => {
  let list: unknown = { stations: [{ name: 'Deep', url: 'https://tv.example.com/a.m3u8' }] }
  for (let i = 0; i < 60; i++) list = { name: 'G', groups: [list] }
  expect(parseW3U(JSON.stringify(list), 'p').channels).toEqual([])
})
