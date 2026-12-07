import { settingsStore } from '../../lib/store/settings'

/** Gives a server the name Marquee shows for it; an empty name keeps the one it had. */
export function renameServer(id: string, name: string) {
  const trimmed = name.trim()
  if (!trimmed) return
  settingsStore.set((st) => ({ servers: st.servers.map((x) => (x.id === id ? { ...x, name: trimmed } : x)) }))
}
