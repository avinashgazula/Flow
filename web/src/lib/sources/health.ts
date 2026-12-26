import { useSyncExternalStore } from 'react'

/** How each provider answered the last time it was asked, for Settings → Sources. A list that comes back short says which
 *  provider was missing only while it is open; this is where to look for the one that is always slow, or needs signing in
 *  again. Kept for this visit only, and never stored: it says nothing about what was looked for. The same words as FlowKit's
 *  SourceHealth. */
export type SourceHealth = { tookMs: number; error?: string }

const last = new Map<string, SourceHealth>()
const listeners = new Set<() => void>()
let version = 0

function changed() {
  version += 1
  for (const listener of listeners) listener()
}

export function noteHealth(providerId: string, health: SourceHealth): void {
  last.set(providerId, health)
  changed()
}

/** Goes with the saved searches: nothing is said about a provider until it is asked again. */
export function forgetHealth(): void {
  if (!last.size) return
  last.clear()
  changed()
}

/** "Answered in 0.8 s", or what went wrong. Nothing before it has been asked. */
export function healthText(health: SourceHealth | undefined): string | undefined {
  if (!health) return undefined
  if (health.error) return health.error
  const seconds = health.tookMs / 1000
  return `Answered in ${seconds < 10 ? Math.max(seconds, 0.1).toFixed(1) : Math.round(seconds)} s`
}

export const healthOf = (providerId: string): SourceHealth | undefined => last.get(providerId)

export function useSourceHealth(): (providerId: string) => string | undefined {
  useSyncExternalStore((listener) => { listeners.add(listener); return () => listeners.delete(listener) }, () => version)
  return (id) => healthText(last.get(id))
}
