import type { PlaybackRequest, Source } from './types'

// Carry the selected URL and its alternatives across the in-app navigation without putting
// provider credentials in browser history. Reloads and direct links use the ordinary lookup.
let pending: { key: string; picked: Source; candidates: Source[]; expires: number } | undefined

function titleKey(request: Pick<PlaybackRequest, 'type' | 'tmdbId' | 'season' | 'episode'>): string {
  return [request.type, request.tmdbId, request.season, request.episode].join(':')
}

export function carrySelection(request: PlaybackRequest, picked: Source, candidates: Source[]) {
  pending = { key: titleKey(request), picked, candidates, expires: Date.now() + 30_000 }
}

export function recentSelection(request: Parameters<typeof titleKey>[0], sourceId?: string) {
  if (pending && Date.now() >= pending.expires) pending = undefined
  return pending && pending.picked.id === sourceId && pending.key === titleKey(request) ? pending : undefined
}
