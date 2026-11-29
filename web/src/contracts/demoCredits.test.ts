import { demoTmdb } from '../lib/tmdb/demo'
import { contract } from './support'

/* Sample data's credits (testdata/contracts/demo-credits.json, FlowKit's DemoCatalog.credits): read back through the
   demo's TMDB answers, as the pages read them, so the website shows the same people with the same photos as the apps. */

type Json = Record<string, any>
const pick = (o: Json, keys: string[]) => Object.fromEntries(keys.map((k) => [k, o[k] ?? null]))

contract('demo-credits', async ({ op, input }) => {
  if (op === 'credits') {
    const detail = (await demoTmdb(input.path, {})) as Json
    return {
      cast: (detail.credits.cast as Json[]).map((c) => pick(c, ['id', 'name', 'character', 'profile_path'])),
      crew: (detail.credits.crew as Json[]).map((c) => pick(c, ['id', 'name', 'job', 'profile_path'])),
    }
  }
  if (op === 'person') {
    const person = (await demoTmdb(`/person/${input.id}`, {})) as Json
    const credited = [...person.combined_credits.cast, ...person.combined_credits.crew].map((t: Json) => t.id as number)
    return { ...pick(person, ['name', 'profile_path', 'known_for_department']), credited_in: [...new Set(credited)].sort((a, b) => a - b) }
  }
  throw new Error(`unknown op ${op}`)
})
