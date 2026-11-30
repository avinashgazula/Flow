import { useEffect, useMemo, useRef, useState } from 'react'
import { searchSources, type PlaybackRequest, type SearchUpdate } from '../../lib/sources'
import { normaliseSourceOrdering } from '../../lib/sources/sourceSettings'
import { settingsStore, useSettings, type Settings } from '../../lib/store/settings'
import { libraryOriginFor } from '../../lib/sources/lastSource'

/* The title page asks every source for the title as soon as the page has its details, so the "How This Plays"
   label can say what Play would start. The answer is kept for a few minutes: going back to a title, or
   opening the picker from the label, doesn't ask every add-on again. With Prefetch on Detail View off (Settings →
   Metadata) nothing is asked until Play or the picker needs it, as the apps do to save bandwidth. */

const idle: SearchUpdate = { sources: [], providers: [], torrents: 0, finished: false }
const notAsked: SearchUpdate = { ...idle, idle: true }
const keep = 5 * 60_000
const answers = new Map<string, { at: number; update: SearchUpdate }>()

// The viewer's Sources settings are part of the key: a different order or filter is a different answer.
const keyOf = (r: PlaybackRequest, s = settingsStore.get()) => JSON.stringify([
  r.type, r.tmdbId, r.season, r.episode, r.imdbId, r.item.originalLanguage,
  s.sources?.playFromLibraryOnly ? libraryOriginFor(r.type, r.tmdbId) : undefined,
  s.demo, s.sources, s.servers, s.addons, s.webDAV, s.preferredQuality, s.preferHDR, s.audioLanguages,
])

/** The cached, finished answer for this request, if there is one. */
export function cachedSources(request: PlaybackRequest): SearchUpdate | undefined {
  const hit = answers.get(keyOf(request))
  return hit && Date.now() - hit.at < keep ? hit.update : undefined
}

/** What every source offers for `request`, ranked best first, filling in as each answers. `enabled` waits
 *  for the title's details (add-ons look titles up by IMDb id). `again` re-asks. */
export function useSourceSearch(request: PlaybackRequest | undefined, enabled: boolean, again = 0): SearchUpdate {
  const [result, setResult] = useState<{ key: string; update: SearchUpdate }>()
  const latest = useRef(request)
  latest.current = request
  const key = useSettings((settings: Settings) => request ? keyOf(request, settings) : '')
  const prefetch = useSettings((x) => x.prefetchOnDetail !== false)
  const choose = useSettings((x) => !normaliseSourceOrdering(x.sources).autoPlayFirstSource)

  useEffect(() => {
    const r = latest.current
    if (!enabled || !r || !prefetch) return
    const hit = again === 0 ? cachedSources(r) : undefined
    if (hit) {
      setResult({ key, update: hit })
      return
    }
    const controller = new AbortController()
    setResult({ key, update: idle })
    searchSources(r, {
      signal: controller.signal,
      onUpdate: (u) => {
        if (controller.signal.aborted) return
        setResult({ key, update: u })
        if (u.finished && u.sources.length > 0 && u.providers.every((provider) => provider.state === 'done')) {
          for (const [id, hit] of answers) if (Date.now() - hit.at >= keep) answers.delete(id)
          answers.set(key, { at: Date.now(), update: u })
        }
      },
    }).catch(() => {
      // Left the page, or asked again: the newer search reports instead.
    })
    return () => controller.abort()
  }, [enabled, key, again, prefetch])

  const update = result?.key === key ? result.update : idle
  return useMemo(() => ({ ...(prefetch && enabled ? update : notAsked), choose }), [prefetch, enabled, update, choose])
}
