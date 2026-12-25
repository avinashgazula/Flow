import { del, get, set } from 'idb-keyval'
import type { Channel, EPG } from './types'

export { fingerprint } from '../fingerprint'

/* What was downloaded last, in IndexedDB, so Live TV opens on the channels and the guide at once and
   only goes back to the providers once the refresh time has passed. IndexedDB can be missing or refuse
   (private windows), and then Live TV just downloads every time. */

export interface LiveCache {
  /** When it was downloaded, in milliseconds since the epoch. */
  at: number
  channels: Channel[]
  /** Empty when no provider had a guide. */
  epg: EPG
  /** The providers that didn't answer, and when they were last asked. Their channels are the ones from before, or absent. */
  missing?: { ids: string[]; triedAt: number }
}

/** How long to leave a provider that didn't answer before asking it again. */
export const retryAfter = 10 * 60_000

/** v2: M3U channels are named by guide id and name (channelIDs.ts), not by their place in the playlist. */
const prefix = 'flow.livetv.v2.'
const oldPrefix = 'flow.livetv.v1.'

export async function readCache(key: string): Promise<LiveCache | undefined> {
  try {
    void del(oldPrefix + key).catch(() => {})
    const cached = await get<LiveCache>(prefix + key)
    return cached && Array.isArray(cached.channels) && cached.epg && typeof cached.at === 'number' ? cached : undefined
  } catch {
    return undefined
  }
}

export async function writeCache(key: string, value: LiveCache) {
  try {
    await set(prefix + key, value)
  } catch {
    // Not saved: the next visit downloads again.
  }
}

export async function clearCache(key: string) {
  try {
    await del(prefix + key)
  } catch {
    // Nothing to remove.
  }
}

/** Whether something downloaded at `at` is still new enough. A guide that came back empty is tried again
 *  after an hour, however long the refresh time is. */
export function isFresh(at: number, refreshHours: number, now: number, hasGuide = true): boolean {
  const hours = hasGuide ? refreshHours : Math.min(refreshHours, 1)
  return now - at < hours * 3_600_000 && at <= now + 60_000
}
