/* Share Diagnostics on the website, as in the apps (docs/DIAGNOSTICS.md): what went wrong while playing, as numbers and short
   codes, sent to the account's server. Off until someone turns it on. There is nowhere here to put a sentence: a title, an
   address or an error's own words could say what someone watches or where from. */

import { settingsStore } from './store/settings'

export interface DiagnosticEvent {
  /** Milliseconds since 1970. */
  t: number
  k: string
  s?: string
  n?: Record<string, number>
  x?: Record<string, string>
}

const queueKey = 'flow.diagnostics.events'
const installKey = 'flow.diagnostics.install'
/** The oldest go first: weeks with no connection mustn't fill the browser's storage. */
export const maxQueued = 300
const batch = 100

/** One short word. Anything that could be read as an address or a sentence loses what would make it readable. */
export function code(text: string): string {
  if (/:\/\/|@/.test(text)) return 'withheld'
  return text.replace(/[^\w\-.:+/ ]/g, '').slice(0, 48)
}

export function event(kind: string, numbers: Record<string, number | undefined> = {}, codes: Record<string, string | undefined> = {}, screen = 'player', now = Date.now()): DiagnosticEvent {
  const n = Object.fromEntries(Object.entries(numbers).flatMap(([k, v]) => (v !== undefined && Number.isFinite(v) ? [[k, Math.round(v * 1000) / 1000]] : [])))
  const x = Object.fromEntries(Object.entries(codes).flatMap(([k, v]) => (v ? [[k, code(v)]] : [])))
  return { t: now, k: kind, s: screen, ...(Object.keys(n).length ? { n } : {}), ...(Object.keys(x).length ? { x } : {}) }
}

/** The kind of device and browser from its user agent, never the string itself. */
export function deviceOf(agent: string, touchPoints = 0): { device: string; os: string } {
  const device = /iPhone/.test(agent) ? 'iPhone' : /iPad/.test(agent) || (/Macintosh/.test(agent) && touchPoints > 1) ? 'iPad' : /Android/.test(agent) ? 'Android'
    : /Macintosh/.test(agent) ? 'Mac' : /Windows/.test(agent) ? 'Windows' : /Linux/.test(agent) ? 'Linux' : 'other'
  const system = /OS (\d+[_.]\d+)/.exec(agent)?.[1]?.replace('_', '.') ?? /Android (\d+)/.exec(agent)?.[1] ?? ''
  const browser = /(CriOS|FxiOS|EdgiOS|Edg|Firefox|Chrome|Version)\/(\d+(?:\.\d+)?)/.exec(agent)
  const name = browser ? ({ CriOS: 'Chrome', FxiOS: 'Firefox', EdgiOS: 'Edge', Edg: 'Edge', Version: 'Safari' }[browser[1]!] ?? browser[1]!) : 'browser'
  return { device, os: [system, name, browser?.[2]].filter(Boolean).join(' ') }
}

const on = () => {
  const settings = settingsStore.get()
  return settings.shareDiagnostics === true && !settings.demo
}

function read(): DiagnosticEvent[] {
  try {
    const list: unknown = JSON.parse(localStorage.getItem(queueKey) ?? '[]')
    return Array.isArray(list) ? (list as DiagnosticEvent[]) : []
  } catch {
    return []
  }
}

function write(list: DiagnosticEvent[]) {
  try {
    if (list.length) localStorage.setItem(queueKey, JSON.stringify(list.slice(-maxQueued)))
    else localStorage.removeItem(queueKey)
  } catch {
    // Without storage there is nothing to keep it in.
  }
}

function install(): string {
  const kept = localStorage.getItem(installKey)
  if (kept) return kept
  const made = crypto.randomUUID()
  localStorage.setItem(installKey, made)
  return made
}

let timer: ReturnType<typeof setTimeout> | undefined
let sending = false

/** Keeps an event and sends it a moment later. A phone can throw the page away at any time, so what is kept is on disk first. */
export function record(happened: DiagnosticEvent, soon = 1500) {
  if (!on()) return
  write([...read(), happened])
  clearTimeout(timer)
  timer = setTimeout(() => void flush(), soon)
}

export async function flush(): Promise<void> {
  if (sending || !on()) return
  const events = read().slice(0, batch)
  if (!events.length) return
  sending = true
  try {
    const { sendDiagnostics } = await import('./account/engine')
    const { device, os } = deviceOf(navigator.userAgent, navigator.maxTouchPoints)
    const sent = await sendDiagnostics({ v: 1, install: install(), platform: 'web', os, device, build: `web ${import.meta.env.VITE_BUILD ?? 'local'}`, images: {}, events })
    if (!sent) return
    // Others may have been added while this was on its way.
    write(read().slice(events.length))
  } catch {
    // No connection: they stay for next time.
  } finally {
    sending = false
  }
  if (read().length) timer = setTimeout(() => void flush(), 1500)
}

/** Sends what an earlier visit left behind, and forgets everything when sharing is turned off. */
export function startDiagnostics() {
  if (on()) timer = setTimeout(() => void flush(), 5000)
  let was = on()
  settingsStore.subscribe(() => {
    if (was && settingsStore.get().shareDiagnostics !== true) {
      clearTimeout(timer)
      write([])
      try {
        localStorage.removeItem(installKey)
      } catch {
        // Nothing was kept.
      }
    }
    was = on()
  })
}
