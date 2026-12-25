/* What Marquee Sync carries and how two copies are merged (docs/SYNC.md, Payload). Pure functions over the
   web's settings, so the rules are tested without a browser or a server.

   The record holds sections. The web understands these: keys (the TMDB, MDBList, TVDB, RatingPosterDB, IntroDB,
   PublicMetaDB, OpenSubtitles, SubDL, SubSource, Trakt and Simkl keys; the rest travel through), accounts (the Trakt and Simkl sign-ins), add-ons, servers, the stream
   proxy, playback, requests (the Seerr connection) and sports (followed teams and their settings), and the rest of
   Settings, one section per group of the apps' settings (preferenceSections, below). Everything else in the record (the other keys, sections a newer app added,
   fields a newer app added inside these) is carried through unchanged. */

import { proxyProblem } from '../sources/proxy'
import { exportSetup, settingsFromSetup, setupFormat, setupVersion } from '../setup/codec'
import { defaultSettings, type AddonConfig, type ServerConfig, type Settings, type TraktToken } from '../store/settings'
import { isSubtitleStyle, normaliseSubtitleStyle } from '../store/subtitleStyle'
import { defaultSports, type SportsSettings, type SportsTeam } from '../sports/types'

/** Everything else in Settings: one section per group of the apps' settings, in the apps' own shape (the setup file's,
 *  lib/setup/codec.ts). The names match FlowKit's FlowSyncSectionName. */
export const preferenceSections = ['general', 'tracking', 'shelves', 'library', 'webdav', 'liveTV', 'sourceRules', 'player', 'subtitles', 'metadata', 'downloads'] as const
export type PreferenceSection = (typeof preferenceSections)[number]
export type SectionName = 'keys' | 'accounts' | 'addons' | 'servers' | 'streamProxy' | 'playback' | 'requests' | 'sports' | PreferenceSection
export const webSections: readonly SectionName[] = ['keys', 'accounts', 'addons', 'servers', 'streamProxy', 'playback', 'requests', 'sports', ...preferenceSections]

type Json = Record<string, unknown>

export interface Section {
  updatedAt: string
  device?: string
  data: unknown
  [extra: string]: unknown
}

export interface Payload {
  v: number
  sections: Record<string, Section>
  [extra: string]: unknown
}

/** What this device remembers about a section: when its value last changed (here or on another device),
 *  who changed it, and the value then, so the next change is noticed by comparing. */
export interface Meta {
  updatedAt: string
  device: string
  snapshot: string
}
export type Metas = Partial<Record<SectionName, Meta>>

const isObject = (v: unknown): v is Json => typeof v === 'object' && v !== null && !Array.isArray(v)
const isString = (v: unknown): v is string => typeof v === 'string'
/** ISO 8601 to the second, as the document writes it: strict parsers on the Apple side want no fraction. */
export const stamp = (date: Date) => date.toISOString().replace(/\.\d{3}Z$/, 'Z')
const time = (iso: unknown) => (isString(iso) ? Date.parse(iso) : NaN)

// MARK: Reading a record

/** The record's plaintext as a payload, or why it can't be used. A newer format is left alone entirely:
 *  writing over it would drop what this version doesn't know. */
export function parsePayload(text: string): { ok: true; payload: Payload } | { ok: false; newer: boolean } {
  let data: unknown
  try {
    data = JSON.parse(text)
  } catch {
    return { ok: false, newer: false }
  }
  if (!isObject(data) || typeof data.v !== 'number' || !isObject(data.sections)) return { ok: false, newer: false }
  if (data.v > 1) return { ok: false, newer: true }
  return { ok: true, payload: data as Payload }
}

/** A section with a readable time and some data; anything else is ignored as if absent. */
function readable(section: unknown): Section | undefined {
  return isObject(section) && Number.isFinite(time(section.updatedAt)) && 'data' in section ? (section as Section) : undefined
}

// MARK: The web's view of each section

/* One entry in `defs` per section the web takes part in. To carry another field or section:
     - a field of an existing section (a new key in `keys`, say): add it to that entry's `value` (what this
       browser writes) and `patch` (what it does with one that arrives). `overlay` already keeps every other
       field of the section as the record had it, which is how introDBAPIKey, publicMetaDBAPIKey, the
       OpenSubtitles keys and the rest travel through without the web reading them;
     - a new section: add its name to SectionName and webSections, and an entry here. `accounts` is the
       example: its `overlay` replaces only `trakt` and `simkl` and leaves the rest of the record as it was.
   Everything else (timestamps, merging, unknown sections) is shared. */
interface SectionDef {
  /** What this browser owns of the section, built from its settings. Also what the section's snapshot is made of. */
  value(s: Settings): unknown
  /** The section's data to write: this browser's value laid over what the record already held. `before` is
   *  this browser's value when it last synced the section (undefined if never), so a field it never had
   *  isn't written as a blank over one another device set. */
  overlay(base: unknown, value: unknown, before?: unknown): unknown
  /** The settings a section's data sets here, or null when it can't be applied. */
  patch(data: unknown, current: Settings): Partial<Settings> | null
  /** Joining a sync normally takes the record's section over this browser's. True when the record's data
   *  would throw away something this browser holds and the record has nothing to say about it. */
  keepOnJoin?(data: unknown, current: Settings): boolean
}

const asKnownServer = (v: unknown): v is Json & { id: string; kind: ServerConfig['kind']; url: string } =>
  isObject(v) && isString(v.id) && isString(v.url) && (v.kind === 'jellyfin' || v.kind === 'emby' || v.kind === 'plex')
const asKnownAddon = (v: unknown): v is Json & { url: string; name: string } => isObject(v) && isString(v.url) && v.url.length > 0 && isString(v.name)

/** The web's fields laid over an object the record already held: fields the web doesn't know stay. */
const overObject = (base: unknown, value: unknown) => ({ ...(isObject(base) ? base : {}), ...(value as Json) })

/** A list laid over the record's: each item keeps the fields the web doesn't know, and items the web can't
 *  represent (a server kind it has no client for) stay at the end. */
function overList(base: unknown, value: unknown, known: (v: unknown) => boolean, key: (item: Json) => unknown): unknown {
  const old = Array.isArray(base) ? base : []
  const kept = new Map(old.filter(known).map((item) => [key(item), item]))
  const items = (value as Json[]).map((item) => ({ ...kept.get(key(item)), ...item }))
  return [...items, ...old.filter((item) => !known(item))]
}

/** A Trakt token as the document writes it: the apps' field names, and a time to the second. */
function tokenOut(t: TraktToken): Json {
  const expires = time(t.expiresAt)
  return { accessToken: t.accessToken, refreshToken: t.refreshToken, expiresAt: Number.isFinite(expires) ? stamp(new Date(expires)) : null, redirectURI: t.redirectURI }
}

/** A Trakt token from the record, or undefined when it has no access token. */
export function readToken(v: unknown): TraktToken | undefined {
  if (!isObject(v) || !isString(v.accessToken) || !v.accessToken) return undefined
  return {
    accessToken: v.accessToken,
    refreshToken: isString(v.refreshToken) && v.refreshToken ? v.refreshToken : null,
    expiresAt: Number.isFinite(time(v.expiresAt)) ? (v.expiresAt as string) : null,
    redirectURI: isString(v.redirectURI) && v.redirectURI ? v.redirectURI : null,
  }
}

/** The keys that go up only once this browser has one, and come down only when the record has one: the settings field
 *  and the name the document gives it. A browser that never set one can't clear the apps' copy, so clearing one on the
 *  website stays local. */
const optionalKeys = [
  ['mdblistKey', 'mdblistAPIKey'],
  ['tvdbKey', 'tvdbAPIKey'],
  ['rpdbKey', 'rpdbAPIKey'],
  ['introDBKey', 'introDBAPIKey'],
  ['publicMetaDBKey', 'publicMetaDBAPIKey'],
  ['openSubtitlesKey', 'openSubtitlesAPIKey'],
  ['openSubtitlesUsername', 'openSubtitlesUsername'],
  ['openSubtitlesPassword', 'openSubtitlesPassword'],
  ['subdlKey', 'subdlAPIKey'],
  ['subSourceKey', 'subSourceAPIKey'],
  ['wyzieKey', 'wyzieAPIKey'],
] as const

/** The Seerr connection in a record: an address a page can call and a key, or undefined for anything else. */
function readSeerr(v: unknown): Settings['seerr'] {
  if (!isObject(v) || !isString(v.url) || !isString(v.apiKey) || !v.apiKey.trim()) return undefined
  try {
    const { protocol } = new URL(v.url)
    return protocol === 'https:' || protocol === 'http:' ? { url: v.url.trim(), key: v.apiKey.trim() } : undefined
  } catch {
    return undefined
  }
}

const asKnownTeam = (v: unknown): v is Json & { id: string; name: string } => isObject(v) && isString(v.id) && v.id.length > 0 && isString(v.name) && v.name.length > 0

/** A team from the record, keeping the fields the web models; a null from another writer is the same as absent. */
function readTeam(v: Json & { id: string; name: string }): SportsTeam {
  const team: SportsTeam = { id: v.id, name: v.name }
  for (const field of ['league', 'sport', 'badgeURL', 'country'] as const) {
    const value = v[field]
    if (isString(value) && value) team[field] = value
  }
  return team
}

/** The Sports settings as the document writes them (the apps' `SportsSettings` names), over the defaults. */
const sportsData = (s: Settings): SportsSettings => ({ ...defaultSports, ...s.sports })

// MARK: Everything else

/* The rest of Settings travels in the apps' own shape, one section per group of the apps' settings (`general`, `account`,
   `shelves`...), built and read by the setup file's code (lib/setup/codec.ts), which already maps every web setting to
   the apps' name for it. A field the web doesn't have stays as the record had it. Some fields never travel in these
   sections: what another section already carries (servers, Seerr, add-ons, languages, the subtitle style), and what
   belongs to one device (light or dark, the external player, the download folder, recent channels, remembered sources).
   FlowKit's FlowSyncMapping.preferenceGroups lists the same groups with the same fields left out. */
interface PreferenceGroup {
  /** The apps' settings group the section carries. */
  group: string
  /** Its fields that stay on the device or travel in another section. */
  local: readonly string[]
  /** Web settings another section owns, which a patch from this one must not touch. */
  owned: readonly (keyof Settings)[]
}
const subtitleStyleFields = ['fontScale', 'font', 'weight', 'color', 'edgeStyle', 'background', 'backgroundOpacity', 'verticalPosition'] as const
export const preferenceGroups: Record<PreferenceSection, PreferenceGroup> = {
  general: { group: 'general', local: ['appearance', 'font', 'titleFont'], owned: [] },
  tracking: { group: 'account', local: [], owned: [] },
  shelves: { group: 'shelves', local: [], owned: [] },
  library: { group: 'mediaServers', local: ['servers', 'seerr'], owned: ['servers', 'seerr'] },
  webdav: { group: 'webDAV', local: [], owned: [] },
  liveTV: { group: 'liveTV', local: ['recentChannelIDs'], owned: [] },
  sourceRules: { group: 'sources', local: ['addons', 'lastSources'], owned: ['addons'] },
  player: { group: 'playback', local: ['preferredAudioLanguage', 'audioFallbackLanguage', 'externalPlayer', 'xrayWhenPaused'], owned: ['audioLanguages', 'externalPlayer'] },
  subtitles: { group: 'subtitles', local: ['preferredLanguages', ...subtitleStyleFields], owned: ['subtitleLanguages', 'subtitleStyle'] },
  metadata: { group: 'metadata', local: [], owned: [] },
  downloads: { group: 'downloads', local: ['location'], owned: [] },
}

/** The apps' shape of these settings, made once per settings object: every section reads it. */
const setupCache = new WeakMap<Settings, Json>()
function setupOf(s: Settings): Json {
  let built = setupCache.get(s)
  if (!built) {
    built = exportSetup(s, { includeSecrets: true, now: new Date(0) }).settings as Json
    setupCache.set(s, built)
  }
  return built
}

const without = (v: Json, keys: readonly string[]): Json => Object.fromEntries(Object.entries(v).filter(([k]) => !keys.includes(k)))

function preferenceDef(name: PreferenceSection): SectionDef {
  const { group, local, owned } = preferenceGroups[name]
  return {
    value(s) {
      const v = setupOf(s)[group]
      return isObject(v) ? without(v, local) : (v ?? null)
    },
    // A list (the shelves, the WebDAV shares) is the web's whole; an object keeps the fields only the apps have.
    overlay: (base, value) => (Array.isArray(value) || value === null ? value : overObject(isObject(base) ? without(base, local) : base, value)),
    patch(data, current) {
      if (!isObject(data) && !Array.isArray(data)) return null
      const settings = { [group]: isObject(data) ? without(data, local) : data }
      // A setup file can leave passwords out, and keeps the ones here; synced lists are whole, so one that isn't there was cleared.
      const bare = { ...current, webDAV: undefined, liveTV: { ...current.liveTV, providers: isObject(data) && Array.isArray(data.providers) ? [] : current.liveTV.providers } }
      const patch: Partial<Settings> = settingsFromSetup({ format: setupFormat, version: setupVersion, exportedAt: '', settings }, bare)
      for (const key of owned) delete patch[key]
      return Object.keys(patch).length ? patch : null
    },
  }
}

const defs: Record<SectionName, SectionDef> = {
  keys: {
    // The key baked into a build is the site's, not the person's: it isn't theirs to sync.
    // The optional keys go up only once this browser has one, so a browser that never set them can't clear the apps'
    // copy; clearing one on the website therefore stays local. The client ids are the other
    // way: written as null so a cleared one travels, except that the overlay below drops a null this browser
    // never had a value for.
    value: (s) => ({
      tmdbAPIKey: s.tmdbKey && s.tmdbKey !== defaultSettings.tmdbKey ? s.tmdbKey : null,
      ...Object.fromEntries(optionalKeys.flatMap(([field, name]) => (s[field] ? [[name, s[field]]] : []))),
      traktClientID: s.traktClientID.trim() || null,
      simklClientID: s.simklClientID.trim() || null,
    }),
    overlay(base, value, before) {
      const mine = { ...(value as Json) }
      const was = isObject(before) ? before : {}
      // Only a client id this browser had and has since cleared is a deliberate blank.
      for (const field of ['traktClientID', 'simklClientID']) if (mine[field] === null && was[field] == null) delete mine[field]
      return overObject(base, mine)
    },
    patch(data, current) {
      if (!isObject(data)) return null
      const key = isString(data.tmdbAPIKey) ? data.tmdbAPIKey.trim() : ''
      const text = (v: unknown) => (isString(v) ? v.trim() : '')
      // A client id the record doesn't mention at all (an older app wrote it) is left as it is here.
      const clientID = (field: 'traktClientID' | 'simklClientID') => (field in data ? { [field]: text(data[field]) } : {})
      // A key from another device is a way in: a browser that hasn't been set up needn't ask again.
      return {
        tmdbKey: key || defaultSettings.tmdbKey,
        ...Object.fromEntries(optionalKeys.flatMap(([field, name]) => (text(data[name]) ? [[field, text(data[name])]] : []))),
        ...clientID('traktClientID'),
        ...clientID('simklClientID'),
        ...(key && !current.onboarded ? { onboarded: true } : {}),
      }
    },
  },
  accounts: {
    // Simkl goes up once this browser has a sign-in, and a sign-out it had made travels as null; a browser that never
    // signed in to Simkl leaves the apps' token as the record has it.
    value: (s) => ({ trakt: s.traktAccount ? tokenOut(s.traktAccount) : null, ...(s.simklAccount ? { simkl: tokenOut(s.simklAccount) } : {}) }),
    overlay(base, value, before) {
      const was = isObject(base) ? base : {}
      const mine = value as Json
      const trakt = mine.trakt
      const had = isObject(before) && isObject(before.simkl)
      // Anything else in the section stays as the record had it; so do fields on a token the web doesn't know.
      // The record's own copy stays as it is while it says the same thing (an app writes fewer fields than the web reads).
      const same = isObject(mine.simkl) && JSON.stringify(readToken(was.simkl)) === JSON.stringify(readToken(mine.simkl))
      const simkl = same ? was.simkl : isObject(mine.simkl) ? { ...(isObject(was.simkl) ? was.simkl : {}), ...mine.simkl } : had ? null : was.simkl
      return { ...was, trakt: trakt === null ? null : { ...(isObject(was.trakt) ? was.trakt : {}), ...(trakt as Json) }, ...(simkl === undefined ? {} : { simkl }) }
    },
    patch(data) {
      if (!isObject(data)) return null
      const patch: Partial<Settings> = {}
      const token = (field: 'trakt' | 'simkl', set: 'traktAccount' | 'simklAccount') => {
        if (!(field in data)) return
        if (data[field] === null) patch[set] = null
        else {
          const read = readToken(data[field])
          if (read) patch[set] = read
        }
      }
      token('trakt', 'traktAccount')
      token('simkl', 'simklAccount')
      return Object.keys(patch).length ? patch : null
    },
    // A sign-out recorded elsewhere is news; "no sign-in in the record" on joining is not.
    keepOnJoin: (data, current) => (current.traktAccount !== null && !(isObject(data) && readToken(data.trakt))) || (current.simklAccount !== null && !(isObject(data) && readToken(data.simkl))),
  },
  addons: {
    value: (s) => s.addons.map((a) => ({ url: a.url, name: a.name, enabled: a.enabled })),
    overlay: (base, value) => overList(base, value, asKnownAddon, (item) => item.url),
    patch(data, current) {
      if (!Array.isArray(data)) return null
      const have = new Map(current.addons.map((a) => [a.url, a]))
      const addons: AddonConfig[] = data.filter(asKnownAddon).map((a) => ({ ...(have.get(a.url)?.manifest ? { manifest: have.get(a.url)!.manifest } : {}), url: a.url, name: a.name, enabled: a.enabled !== false }))
      return { addons }
    },
  },
  servers: {
    value: (s) => s.servers.map((v) => ({ id: v.id, kind: v.kind, name: v.name, url: v.url, token: v.token, ...(v.userId ? { userId: v.userId } : {}), ...(v.username ? { username: v.username } : {}), ...(v.machineId ? { machineId: v.machineId } : {}) })),
    overlay: (base, value) => overList(base, value, asKnownServer, (item) => item.id),
    patch(data, current) {
      if (!Array.isArray(data)) return null
      const have = new Map(current.servers.map((v) => [v.id, v]))
      const servers: ServerConfig[] = data.filter(asKnownServer).map((v) => ({
        id: v.id,
        kind: v.kind,
        name: isString(v.name) ? v.name : v.url,
        url: v.url,
        token: isString(v.token) ? v.token : '',
        enabled: have.get(v.id)?.enabled ?? true,
        ...(isString(v.userId) && v.userId ? { userId: v.userId } : {}),
        ...(isString(v.username) && v.username ? { username: v.username } : {}),
        ...(isString(v.machineId) && v.machineId ? { machineId: v.machineId } : {}),
      }))
      return { servers }
    },
  },
  streamProxy: {
    value: (s) => ({ template: s.streamProxy.trim() }),
    overlay: overObject,
    patch(data, _current) {
      if (!isObject(data) || !isString(data.template)) return null
      // A template this page can't call (plain http from an https page) is left alone.
      return proxyProblem(data.template) === undefined ? { streamProxy: data.template.trim() } : null
    },
  },
  playback: {
    value: (s) => ({ audioLanguages: s.audioLanguages, subtitleLanguages: s.subtitleLanguages, subtitleStyle: s.subtitleStyle }),
    overlay(base, value) {
      const before = isObject(base) ? base : {}
      const v = value as Json
      return { ...before, ...v, subtitleStyle: { ...(isObject(before.subtitleStyle) ? before.subtitleStyle : {}), ...(v.subtitleStyle as Json) } }
    },
    patch(data, current) {
      if (!isObject(data)) return null
      const languages = (v: unknown) => (Array.isArray(v) ? v.filter((x): x is string => isString(x) && x.length > 0) : undefined)
      const audio = languages(data.audioLanguages)
      const subtitles = languages(data.subtitleLanguages)
      const patch: Partial<Settings> = {
        ...(audio ? { audioLanguages: audio } : {}),
        ...(subtitles ? { subtitleLanguages: subtitles } : {}),
        ...(isSubtitleStyle(data.subtitleStyle) ? { subtitleStyle: normaliseSubtitleStyle({ ...current.subtitleStyle, ...(data.subtitleStyle as Json) }) } : {}),
      }
      return Object.keys(patch).length ? patch : null
    },
  },
  // Written once this browser has a Seerr, or has had one and cleared it (the snapshot then differs): a browser that
  // never connected one writes nothing, so it can't disconnect the apps. A clear travels as null.
  requests: {
    value: (s) => ({ seerr: s.seerr ? { url: s.seerr.url, apiKey: s.seerr.key } : null }),
    overlay(base, value) {
      const before = isObject(base) ? base : {}
      const seerr = (value as Json).seerr
      return { ...before, seerr: seerr === null ? null : { ...(isObject(before.seerr) ? before.seerr : {}), ...(seerr as Json) } }
    },
    patch(data) {
      if (!isObject(data) || !('seerr' in data)) return null
      if (data.seerr === null) return { seerr: undefined }
      const seerr = readSeerr(data.seerr)
      return seerr ? { seerr } : null
    },
    keepOnJoin: (data, current) => current.seerr !== undefined && !(isObject(data) && readSeerr(data.seerr)),
  },
  sports: {
    value: (s) => sportsData(s),
    overlay(base, value) {
      const before = isObject(base) ? base : {}
      const v = value as unknown as SportsSettings
      return { ...before, ...v, followedTeams: overList(before.followedTeams, v.followedTeams, asKnownTeam, (item) => item.id) }
    },
    patch(data, current) {
      if (!isObject(data)) return null
      const patch: Partial<SportsSettings> = {}
      if (Array.isArray(data.followedTeams)) patch.followedTeams = data.followedTeams.filter(asKnownTeam).map(readTeam)
      // A blank or null key reads as unset, which is the free test key; any other shape is left alone.
      if (data.apiKey === null || isString(data.apiKey)) patch.apiKey = (data.apiKey ?? '').trim() || defaultSports.apiKey
      if (typeof data.showScoreSpoilers === 'boolean') patch.showScoreSpoilers = data.showScoreSpoilers
      if (typeof data.chooseChannelOnTap === 'boolean') patch.chooseChannelOnTap = data.chooseChannelOnTap
      return Object.keys(patch).length ? { sports: { ...sportsData(current), ...patch } } : null
    },
    // A record whose Sports are all still the defaults has nothing to say that a configured browser should lose.
    keepOnJoin: (data, current) => !isDefaultSports(sportsData(current)) && isObject(data) && isDefaultSports({ ...defaultSports, ...(defs.sports.patch(data, defaultSettings)?.sports ?? {}) }),
  },
  ...(Object.fromEntries(preferenceSections.map((name) => [name, preferenceDef(name)])) as Record<PreferenceSection, SectionDef>),
}

const isDefaultSports = (v: SportsSettings) => JSON.stringify(v) === JSON.stringify(defaultSports)

/** What the web owns of a section, built from its settings. */
export const localValue = (name: SectionName, s: Settings): unknown => defs[name].value(s)
export const overlay = (name: SectionName, base: unknown, value: unknown, before?: unknown): unknown => defs[name].overlay(base, value, before)
export const settingsPatch = (name: SectionName, data: unknown, current: Settings): Partial<Settings> | null => defs[name].patch(data, current)

/** A snapshot without its null fields. A field added to a section later (the Trakt client id) reads as null
 *  on a device that never set it, which isn't a change from a snapshot made before the field existed. */
function withoutNulls(snapshot: string): string {
  try {
    const v: unknown = JSON.parse(snapshot)
    return isObject(v) ? JSON.stringify(Object.fromEntries(Object.entries(v).filter(([, x]) => x !== null))) : snapshot
  } catch {
    return snapshot
  }
}

/** Fields an earlier version of the website wrote and this one doesn't (the theme, saved under a new name since December 2026). */
const retired: readonly string[] = ['theme']

/** Whether a section was changed here since its snapshot. A preference that came with a new version of the website, still as a
 *  fresh install has it, wasn't: the visit after an update would otherwise put this browser's copy over what was changed elsewhere. */
function differs(name: SectionName, value: unknown, snapshot: string): boolean {
  const before = parsed(snapshot)
  if (!(preferenceSections as readonly string[]).includes(name) || !isObject(value) || !isObject(before)) return withoutNulls(JSON.stringify(value)) !== withoutNulls(snapshot)
  const fresh = localValue(name, defaultSettings) as Json
  const same = (a: unknown, b: unknown) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null)
  return Object.keys(value).some((key) => !same(value[key], key in before ? before[key] : fresh[key]))
    || Object.keys(before).some((key) => !(key in value) && before[key] !== null && !retired.includes(key))
}

const parsed = (snapshot: string | undefined): unknown => {
  try {
    return snapshot === undefined ? undefined : JSON.parse(snapshot)
  } catch {
    return undefined
  }
}

/** Whether a value is what a fresh install has, so a device that was never set up doesn't write it. */
function isEmpty(name: SectionName, value: unknown): boolean {
  return JSON.stringify(value) === JSON.stringify(localValue(name, defaultSettings))
}


// MARK: Merging

/** Stamps every section whose value changed on this device since it was last seen. Called as soon as a
 *  setting changes, so the time is the time of the change, not of the upload three seconds later. */
export function detectChanges(settings: Settings, metas: Metas, now: Date, device: string): { metas: Metas; changed: boolean } {
  const next: Metas = { ...metas }
  let changed = false
  for (const name of webSections) {
    const value = localValue(name, settings)
    const snapshot = JSON.stringify(value)
    const meta = next[name]
    if (meta ? differs(name, value, meta.snapshot) : !isEmpty(name, value)) {
      // Times are to the second, so a change made right after the last one would tie with it and lose.
      // Mine is always at least a second after what it replaces.
      const after = meta ? time(meta.updatedAt) + 1000 : 0
      next[name] = { updatedAt: stamp(new Date(Math.max(now.getTime(), after))), device, snapshot }
      changed = true
    }
  }
  return { metas: next, changed }
}

export interface Merged {
  /** The record to write: the remote one with this device's newer sections laid in. */
  payload: Payload
  /** Settings to change here, from the remote sections that are newer. */
  patch: Partial<Settings>
  metas: Metas
}

/** This browser's side of a section as it may go up. A setting it can't read, such as a theme a newer app added, is a stand-in
 *  here, so the record's own value goes back in its place unless the setting was changed in this browser. FlowKit's
 *  FlowSyncMerge.keepingUnread is the same rule. */
function keepingUnread(name: SectionName, base: unknown, settings: Settings, before: unknown): unknown {
  const mine = localValue(name, settings)
  if (!(preferenceSections as readonly string[]).includes(name) || !isObject(mine) || !isObject(base)) return mine
  const read = localValue(name, { ...settings, ...settingsPatch(name, base, settings) })
  if (!isObject(read)) return mine
  const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)
  return Object.fromEntries(Object.entries(mine).map(([key, value]) => {
    const kept = key in base && same(read[key], value) && (!isObject(before) || same(before[key], value))
    return [key, kept ? base[key] : value]
  }))
}

/** Section by section, the newer `updatedAt` wins. A remote section newer than what this device has is
 *  applied (without bumping its time); a local one newer than the record's goes into the payload; equal
 *  times leave both alone. A device with no time for a section has never set it, so the record's wins
 *  when joining (`adopt`); otherwise a value it holds there is a change like any other. */
export function merge(remote: Payload | null, settings: Settings, metas: Metas, now: Date, device: string, adopt = false): Merged {
  // Joining a sync: what this browser had before is not a change to the shared copy, so a section the
  // record has is taken as it is. (Sections the record lacks still go up.)
  const known: Metas = { ...metas }
  if (adopt) {
    for (const name of webSections) {
      const theirs = readable(remote?.sections[name])
      if (!known[name] && theirs && !defs[name].keepOnJoin?.(theirs.data, settings)) known[name] = { updatedAt: new Date(0).toISOString(), device: '', snapshot: JSON.stringify(localValue(name, settings)) }
    }
  }
  const detected = detectChanges(settings, known, now, device)
  const nextMetas = detected.metas
  const sections: Record<string, Section> = { ...(remote?.sections ?? {}) }
  let working = settings
  let patch: Partial<Settings> = {}

  for (const name of webSections) {
    const mine = nextMetas[name]
    const theirs = readable(remote?.sections[name])
    if (theirs && (!mine || time(theirs.updatedAt) > time(mine.updatedAt))) {
      const change = settingsPatch(name, theirs.data, working)
      if (!change) continue
      working = { ...working, ...change }
      patch = { ...patch, ...change }
      nextMetas[name] = { updatedAt: theirs.updatedAt, device: isString(theirs.device) ? theirs.device : '', snapshot: JSON.stringify(localValue(name, working)) }
    } else if (mine && (!theirs || time(mine.updatedAt) > time(theirs.updatedAt))) {
      const before = parsed(known[name]?.snapshot)
      sections[name] = { ...theirs, updatedAt: mine.updatedAt, device: mine.device, data: overlay(name, theirs?.data, keepingUnread(name, theirs?.data, working, before), before) }
    }
  }
  return { payload: { ...remote, v: 1, sections }, patch, metas: nextMetas }
}
