import { lastSourceStore } from '../sources/lastSource'
import { demoFollowed } from '../sports/demo'
import { libraryStore } from './library'
import { settingsStore } from './settings'

/** Turns sample data off. The sample's library and last-played sources live under keys of their own (see sampleScope), so
 *  this goes back to the person's own, untouched, and forgets the sample's. The sample Sports teams go too. */
export function leaveSample() {
  if (!settingsStore.get().demo) return
  const sampleKeys = [libraryStore.storageKey, lastSourceStore.storageKey]
  // The sample teams go too, but only while they are still exactly the sample's: TheSportsDB's free key is also '123'.
  const sports = settingsStore.get().sports
  const sampleTeams = sports !== undefined && sports.followedTeams.map((t) => t.id).join() === demoFollowed.map((t) => t.id).join()
  settingsStore.set({ demo: false, ...(sampleTeams ? { sports: undefined } : {}) })
  try {
    for (const key of sampleKeys) if (key.startsWith('flow.sample.')) localStorage.removeItem(key)
  } catch {
    // Blocked storage keeps nothing to forget.
  }
}
