import { lastSourceStore } from '../sources/lastSource'
import { demoFollowed } from '../sports/demo'
import { libraryStore } from './library'
import { settingsStore } from './settings'

/** Turns sample data off and takes away what it put in this browser: the sample watchlist, history, resume points and
 *  last-played sources, and the sample Sports teams. Sample data fills the browser's own library, so without this the
 *  sample titles would stay behind, and logging in to an account would merge them into the person's real library. */
export function leaveSample() {
  if (!settingsStore.get().demo) return
  libraryStore.set({ progress: {}, watchlist: [], favourites: [], history: [], watchedEpisodes: {}, ratings: {}, rewatches: {}, shuffled: {}, watchlistOrder: [] })
  lastSourceStore.set({ byTitle: {} })
  // The sample teams go too, but only while they are still exactly the sample's: TheSportsDB's free key is also '123'.
  const sports = settingsStore.get().sports
  const sampleTeams = sports !== undefined && sports.followedTeams.map((t) => t.id).join() === demoFollowed.map((t) => t.id).join()
  settingsStore.set({ demo: false, ...(sampleTeams ? { sports: undefined } : {}) })
}
