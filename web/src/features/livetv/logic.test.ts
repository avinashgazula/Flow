import { describe, expect, it } from 'vitest'
import type { Channel, Programme } from '../../lib/livetv/types'
import { PlaybackError } from '../player/errors'
import { categoryOptions, failureMessage, favouritesGroup, isIPAddressURL, groupsMatching, groupsOf, guideStart, monogram, neighbour, timingText, visibleChannels } from './logic'

const channel = (id: string, name: string, group: string): Channel => ({ id, providerID: 'p', name, group, streamURL: `https://s.example/${id}.m3u8`, hasCatchup: false })
const channels = [channel('1', 'News Desk', 'News'), channel('2', 'Cinema One', 'Movies'), channel('3', 'World 24', 'News'), channel('4', 'Arena', 'Sports')]

describe('groups and filters', () => {
  it('lists groups in the order channels first use them', () => {
    expect(groupsOf(channels)).toEqual(['News', 'Movies', 'Sports'])
  })

  it('puts a channel named in several groups in each of them', () => {
    const list = [channel('1', 'A', 'Movies'), channel('2', 'B', 'General; Movies;;Music;Movies'), channel('3', 'C', ';'), channel('4', 'D', 'News, Sport')]
    expect(groupsOf(list)).toEqual(['Movies', 'General', 'Music', ';', 'News, Sport'])
    expect(visibleChannels(list, { group: 'Movies', favourites: new Set(), search: '' }).map((c) => c.id)).toEqual(['1', '2'])
  })

  it('offers a long playlist by category, favourites first and then by name', () => {
    expect(categoryOptions(['News', 'Animation', 'Group 10', 'Group 9'], true).map((o) => o.label)).toEqual(['All Categories', 'Favourites', 'Animation', 'Group 9', 'Group 10', 'News'])
    expect(categoryOptions(['News'], false).map((o) => o.id)).toEqual(['', 'News'])
  })

  it('Hide Empty Groups keeps only the groups with a channel that matches the search', () => {
    expect(groupsMatching(channels, '')).toEqual(['News', 'Movies', 'Sports'])
    expect(groupsMatching(channels, ' world ')).toEqual(['News'])
    expect(groupsMatching(channels, 'a')).toEqual(['Movies', 'Sports'])
    expect(groupsMatching(channels, 'zzz')).toEqual([])
  })

  it('filters by group, by favourites and by search, in any mix', () => {
    const none = new Set<string>()
    expect(visibleChannels(channels, { favourites: none, search: '' })).toHaveLength(4)
    expect(visibleChannels(channels, { group: 'News', favourites: none, search: '' }).map((c) => c.id)).toEqual(['1', '3'])
    expect(visibleChannels(channels, { group: favouritesGroup, favourites: new Set(['2', '4']), search: '' }).map((c) => c.id)).toEqual(['2', '4'])
    expect(visibleChannels(channels, { group: 'News', favourites: none, search: ' WORLD ' }).map((c) => c.id)).toEqual(['3'])
    expect(visibleChannels(channels, { favourites: none, search: 'zzz' })).toEqual([])
  })

  it('falls back to every channel when the last favourite is gone', () => {
    expect(visibleChannels(channels, { group: favouritesGroup, favourites: new Set(), search: '' })).toHaveLength(4)
  })
})

describe('changing channel', () => {
  it('wraps at either end and has nowhere to go with one channel', () => {
    expect(neighbour(channels, '4', 1)?.id).toBe('1')
    expect(neighbour(channels, '1', -1)?.id).toBe('4')
    expect(neighbour(channels, '2', 1)?.id).toBe('3')
    expect(neighbour(channels.slice(0, 1), '1', 1)).toBeUndefined()
    expect(neighbour(channels, 'gone', 1)?.id).toBe('1')
  })
})

describe('what stands in for a logo', () => {
  it('takes the first letters of the first two words', () => {
    expect(monogram('Marquee News')).toBe('MN')
    expect(monogram('BBC')).toBe('BB')
    expect(monogram('  sky   sports main event ')).toBe('SS')
    expect(monogram('Ñandú TV')).toBe('ÑT')
    expect(monogram('!!!')).toBe('?')
  })
})

describe('the guide window and a programme’s timing', () => {
  const t = Date.parse('2026-03-05T13:41:00Z')
  const programme = (from: number, to: number): Programme => ({ channelID: 'a', title: 'T', start: t + from * 60_000, end: t + to * 60_000 })

  it('starts on a half hour, an hour or so before now', () => {
    const start = guideStart(t)
    expect(start % (30 * 60_000)).toBe(0)
    expect(t - start).toBeGreaterThanOrEqual(30 * 60_000)
    expect(t - start).toBeLessThan(60 * 60_000)
  })

  it('says how long is left, when it starts, or that it ended', () => {
    expect(timingText(programme(-20, 40), t)).toMatch(/ · 40 min left of 60$/)
    expect(timingText(programme(10, 70), t)).toMatch(/ · Starts in 10 min$/)
    expect(timingText(programme(65, 90), t)).toMatch(/ · Starts in 1 h 5 min$/)
    expect(timingText(programme(-90, -30), t)).toMatch(/ · Ended$/)
  })
})

describe('why a channel didn’t open', () => {
  const opened = { skippedTransportStream: false }
  const network = new PlaybackError('x', 'hls.js networkError: levelLoadError', 404)
  const at = (streamURL: string) => ({ name: 'Arena', streamURL })

  it('says the link is dead, not that the proxy is wrong, when its own address has nothing', () => {
    const message = failureMessage(at('https://s.example/4.m3u8'), network, { ...opened, gone: true }, true)
    expect(message).toContain('no longer leads to a stream')
    expect(message).not.toContain('proxy')
  })
  it('mentions the proxy allowing http:// and ports only for such an address', () => {
    expect(failureMessage(at('http://s.example/4.m3u8'), network, opened, true)).toContain('once it has a TOKEN')
    expect(failureMessage(at('https://s.example:8080/4.m3u8'), network, opened, true)).toContain('once it has a TOKEN')
    expect(failureMessage(at('https://s.example/4.m3u8'), network, opened, true)).not.toContain('TOKEN')
    expect(failureMessage(at('https://s.example/a?t=b:80'), network, opened, true)).not.toContain('TOKEN')
    // Nothing on screen points at a folder in the repository.
    expect(failureMessage(at('http://s.example/4.m3u8'), network, opened, true)).not.toContain('web/proxy')
  })
  it('says a Cloudflare Worker can’t fetch an address given as an IP number', () => {
    const ip = at('http://45.142.104.86/stream/25/index.m3u8')
    for (const said of ['', ' It said: “The file’s host (45.142.104.86) answered 403. It said: “error code: 1003””']) {
      expect(failureMessage(ip, network, opened, true, said)).toContain('an IP number, which a Cloudflare Worker can’t fetch')
    }
    // Another proxy's own reason still comes through, and a named host isn't called an IP number.
    expect(failureMessage(ip, network, opened, true, ' It said: “Upstream timed out.”')).toContain('Upstream timed out')
    expect(failureMessage(at('http://s.example/4.m3u8'), network, opened, true)).not.toContain('IP number')
    expect(isIPAddressURL('http://[2001:db8::1]:8080/a.m3u8')).toBe(true)
    expect(isIPAddressURL('https://s.example:8080/a.m3u8')).toBe(false)
    expect(isIPAddressURL('not an address')).toBe(false)
  })
  it('passes on the proxy’s own reason for turning a channel away', () => {
    const said = ' It said: “s.example isn’t in ALLOWED_HOSTS.”'
    const message = failureMessage(at('http://s.example/4.m3u8'), network, opened, true, said)
    expect(message).toBe('Arena didn’t start: your stream proxy turned it away. It said: “s.example isn’t in ALLOWED_HOSTS.”')
  })
  it('gives the reason nothing could be tried', () => {
    expect(failureMessage(at('http://s.example/4'), undefined, { ...opened, problem: 'This page is on HTTPS.' }, false)).toBe('This page is on HTTPS.')
    expect(failureMessage(at('https://s.example/4.ts'), undefined, { skippedTransportStream: true }, false)).toContain('raw MPEG-TS')
    expect(failureMessage(at(''), undefined, opened, false)).toContain('Check its address')
  })
  it('keeps the player’s own words when the stream arrived but can’t play', () => {
    expect(failureMessage(at('https://s.example/4.m3u8'), new PlaybackError('This stream is protected.', 'hls.js keySystemError: x'), opened, true)).toBe('This stream is protected.')
  })
  it('suggests a proxy when there is none', () => {
    expect(failureMessage(at('https://s.example/4.m3u8'), network, opened, false)).toContain('Add a stream proxy')
  })
})
