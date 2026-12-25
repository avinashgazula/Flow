import { clear } from 'idb-keyval'
import { queryClient } from './queryClient'
import { clearHeaderCache } from './remux/headerCache'
import { resetStores } from './store/createStore'

/* Back to a browser Marquee has never run in. Everything it keeps goes unless it is named here, so that something added later,
   with a login or an address in it, isn't missed: the lists of what to clear that this replaced were each missing some. */

/** The address of the account server, needed to log in again, and the name media servers know this browser by. */
const kept = new Set(['flow.account.server', 'flow.deviceId'])

function forgetKeys(place: 'localStorage' | 'sessionStorage') {
  try {
    const storage = globalThis[place]
    const keys = Array.from({ length: storage.length }, (_, i) => storage.key(i))
    for (const key of keys) if (key?.startsWith('flow.') && !kept.has(key)) storage.removeItem(key)
  } catch {
    // Blocked storage keeps nothing to forget.
  }
}

/** What is on screen and in local storage goes at once; the databases (the guide, Simkl's library, saved screens) are gone when
 *  this resolves. */
export async function forgetDevice(): Promise<void> {
  // The storage first: with the account and sync gone from it, the settings emptying below isn't sent to the other devices.
  forgetKeys('localStorage')
  forgetKeys('sessionStorage')
  resetStores()
  queryClient.clear()
  // Without IndexedDB there is nothing saved.
  await Promise.allSettled([(async () => clear())(), clearHeaderCache()])
}
