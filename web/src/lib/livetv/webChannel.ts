import { planFor } from './access'
import { fetchPlanned } from './net'
import { splitSignIn } from './signIn'
import type { Channel } from './types'

/* Channels that are web pages (W3U lists have them). A page is only ever shown as itself, in a frame of its own or in the
   viewer's browser: nothing is read out of it, and it is told no sign-in. */

/** The page's address as a browser should open it. */
export const pageOf = (channel: Pick<Channel, 'streamURL'>) => splitSignIn(channel.streamURL).url

/** Whether a page can be put in a frame here. A secure site can't frame an insecure page, and one from this site's own address
 *  would share its storage, sign-ins included. Whether the page itself allows it can't be known: a browser doesn't say. */
export function canFrame(page: string, here: string = location.origin): boolean {
  try {
    const url = new URL(page)
    return url.protocol === 'https:' && url.origin !== here
  } catch {
    return false
  }
}

const streamTypes = /mpegurl$|^application\/dash\+xml$|^video\/|^audio\//

/** What an address turned out to be, by the type of what its server sends. When the server won't say (most don't answer
 *  another site's page), it is left to the player to try. */
export async function askWhatItIs(channel: Channel, signal: AbortSignal): Promise<'stream' | 'page'> {
  try {
    const { response } = await fetchPlanned(channel.streamURL, planFor(channel.streamURL), { signal, timeoutMs: 8_000 })
    const type = (response.headers.get('content-type') ?? '').split(';')[0]!.trim().toLowerCase()
    // A live stream has no end: only what it is was wanted.
    void response.body?.cancel().catch(() => {})
    if (streamTypes.test(type)) return 'stream'
    return type === 'text/html' || type === 'application/xhtml+xml' ? 'page' : 'stream'
  } catch (error) {
    if (signal.aborted) throw error
    return 'stream'
  }
}
