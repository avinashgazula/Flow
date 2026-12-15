import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { groupsIn } from '../features/livetv/logic'
import { isNew } from './airDates'
import { parseM3U } from './livetv/m3u'
import { readLiveStreams } from './livetv/xtream'
import type { Channel } from './livetv/types'
import { formatCompact } from './time'

/* The cases in fixtures/shared, which FlowKit's SharedFixtureTests check too: one answer on every screen. */

const load = <T>(name: string): T => JSON.parse(readFileSync(new URL(`../../../fixtures/shared/${name}.json`, import.meta.url), 'utf8')) as T

describe('shared fixtures', () => {
  it('writes lengths as the apps do', () => {
    for (const c of load<{ minutes: number; text: string }[]>('durations')) expect(formatCompact(c.minutes * 60)).toBe(c.text)
  })

  it('splits channel groups as the apps do', () => {
    for (const c of load<{ group: string; groups: string[] }[]>('channel-groups')) {
      expect(groupsIn({ group: c.group } as Channel), c.group).toEqual(c.groups)
    }
  })

  it('reads M3U playlists as the apps do', () => {
    type Want = { name: string; group: string; streamURL: string; epgID?: string; languages?: string[] }
    for (const c of load<{ name: string; text: string; channels: Want[] }[]>('m3u')) {
      const channels = parseM3U(c.text, 'p').channels
      expect(channels.map((ch) => ch.name), c.name).toEqual(c.channels.map((ch) => ch.name))
      channels.forEach((got, i) => {
        const want = c.channels[i]!
        expect(got.group, c.name).toBe(want.group)
        expect(got.streamURL, c.name).toBe(want.streamURL)
        expect(got.epgID, c.name).toBe(want.epgID)
        expect(got.languages, c.name).toEqual(want.languages)
      })
    }
  })

  it('reads Xtream channel lists as the apps do', () => {
    for (const c of load<{ name: string; body: unknown; ids: string[]; signedOut: boolean }[]>('xtream-live-streams')) {
      const live = readLiveStreams(c.body)
      expect(live.rows.map((r) => String(r['stream_id'])), c.name).toEqual(c.ids)
      expect(live.signedOut, c.name).toBe(c.signedOut)
    }
  })

  it('calls an episode new as the apps do', () => {
    const noon = new Date()
    noon.setHours(12, 0, 0, 0)
    const iso = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
    for (const c of load<{ name: string; airedDaysAgo: number; watched: boolean; isNew: boolean }[]>('new-episode')) {
      const aired = new Date(noon)
      aired.setDate(aired.getDate() - c.airedDaysAgo)
      expect(isNew(iso(aired), noon.getTime()) && !c.watched, c.name).toBe(c.isNew)
    }
  })
})
