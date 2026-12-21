// Marquee Accounts: the encrypted values of each account, kept in the D1 database bound as ACCOUNTS, or in the KV
// namespace bound as SYNC when there is no database. The Worker never sees what's inside: devices encrypt before they
// upload. The contract is docs/SYNC.md.
//
// D1 is the better home. KV's free plan allows 1,000 writes a day, and a read can lag a write made elsewhere by up to
// a minute, so two devices can both pass the revision check. D1 checks the revision in the same statement as the
// write, and allows 100,000 written rows a day. A Worker that has both moves each account from KV into D1 the first
// time one of its devices signs in (accounts-d1.js), so nobody has to reconnect.
//
//   POST    /account/<id>              create the account (authenticates by the auth key it is created with)
//   GET     /account/<id>              the list of values: { createdAt, sections: { <name>: { rev, updatedAt, size } } }
//   DELETE  /account/<id>              delete the account and every value
//   GET | PUT | DELETE  /account/<id>/<section>
//
// There is no TOKEN here: a token would have to ship in the public website. A request proves itself with
// `Authorization: Bearer <auth>`, which only someone who knows the account number can derive, and the
// Worker slows guessing down instead: 20 failed requests (unknown account, wrong key) per address in ten
// minutes answer 429, and so do more than 10 new accounts an hour from one address.

import { accountCorsHeaders, originAllowed, parseList, tokenMatches } from './match.js'
import { d1Store } from './accounts-d1.js'

/** The biggest value accepted, in characters of its blob. */
export const maxBlob = 256 * 1024
/** Sections an account may hold, so a stolen key can't fill the namespace. */
export const maxSections = 400
/** Failed requests an address may make in `failWindow` seconds before it is refused. */
export const maxFailures = 20
export const failWindow = 600
/** Accounts an address may create in `createWindow` seconds. */
export const maxCreates = 10
export const createWindow = 3600

const idPattern = /^[0-9a-f]{32}$/
const sectionPattern = /^[a-z0-9][a-z0-9-]{0,39}$/

export const isAccountPath = (pathname) => pathname === '/account' || pathname.startsWith('/account/')

const headersFor = (cors, type, extra) => ({ ...cors, 'Cache-Control': 'no-store', ...(type ? { 'Content-Type': type } : {}), ...extra })
export const reply = (status, message, cors, extra) => new Response(message, { status, headers: headersFor(cors, 'text/plain; charset=utf-8', extra) })
const json = (status, body, cors) => new Response(JSON.stringify(body), { status, headers: headersFor(cors, 'application/json; charset=utf-8') })
const noContent = (cors) => new Response(null, { status: 204, headers: headersFor(cors) })

/** Unknown account and wrong key say the same words, so nobody can tell which it was. */
const notFound = (cors) => reply(404, 'No account matches that number.', cors)
const tooMany = (cors, seconds) => reply(429, 'Too many tries from here. Wait ten minutes, then try again.', cors, { 'Retry-After': String(seconds) })

async function sha256hex(text) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('')
}

function bearer(request) {
  const m = /^Bearer\s+(\S+)\s*$/i.exec(request.headers.get('Authorization') ?? '')
  return m ? m[1] : null
}

export const recordKey = (id) => `acct:${id}`
export const sectionKey = (id, section) => `acct:${id}:${section}`

export async function readJSON(kv, key) {
  const raw = await kv.get(key)
  if (!raw) return null
  try {
    const value = typeof raw === 'string' ? JSON.parse(raw) : raw
    return value && typeof value === 'object' ? value : null
  } catch {
    return null
  }
}

// MARK: Storage

/** Accounts in KV, as before D1. Compare-then-write is best effort here: KV has no transactions. */
export function kvStore(kv) {
  return {
    account: (id) => readJSON(kv, recordKey(id)),
    // KV holds everything already, so there's nothing to move.
    ready: async () => true,
    async createAccount(id, record) {
      if (await readJSON(kv, recordKey(id))) return false
      await kv.put(recordKey(id), JSON.stringify(record))
      return true
    },
    async sections(id) {
      return (await listKeys(kv, id)).map((key) => ({ name: key.name.slice(recordKey(id).length + 1), rev: key.metadata?.rev ?? 0, updatedAt: key.metadata?.updatedAt ?? null, size: key.metadata?.size ?? 0 }))
    },
    async section(id, name) {
      const stored = await readJSON(kv, sectionKey(id, name))
      return stored && typeof stored.blob === 'string' && Number.isInteger(stored.rev) ? { rev: stored.rev, blob: stored.blob, updatedAt: stored.updatedAt } : null
    },
    async write(id, name, rev, blob, updatedAt) {
      const stored = await this.section(id, name)
      if (rev !== (stored?.rev ?? 0)) return { conflict: stored }
      if (!stored && (await listKeys(kv, id)).length >= maxSections) return { full: true }
      const next = { rev: rev + 1, blob, updatedAt }
      await kv.put(sectionKey(id, name), JSON.stringify(next), { metadata: { rev: next.rev, updatedAt, size: blob.length } })
      return { rev: next.rev }
    },
    deleteSection: (id, name) => kv.delete(sectionKey(id, name)),
    deleteAccount: (id) => deleteAll(kv, id),
    // A counter that expires `window` seconds after its first count. Best effort: KV has no atomic increment, so two
    // requests at the same instant may count once. That is fine for a brake.
    async count(key, window, now) {
      const stored = await readJSON(kv, key)
      return stored && Number.isInteger(stored.n) && Number.isFinite(stored.start) && now - stored.start < window * 1000 ? stored : { n: 0, start: now }
    },
    async bump(key, window, now) {
      const current = await this.count(key, window, now)
      const left = Math.max(60, Math.ceil(window - (now - current.start) / 1000))
      await kv.put(key, JSON.stringify({ n: current.n + 1, start: current.start }), { expirationTtl: left })
    },
  }
}

/** The database when there is one, else KV, else nothing. */
function storeFor(env) {
  const kv = env.SYNC && typeof env.SYNC.get === 'function' ? env.SYNC : null
  if (env.ACCOUNTS && typeof env.ACCOUNTS.prepare === 'function') return d1Store(env.ACCOUNTS, kv)
  return kv ? kvStore(kv) : null
}

/** The address, hashed: the counters hold no addresses. */
const who = async (request) => (await sha256hex(`marquee-account:${request.headers.get('CF-Connecting-IP') ?? 'local'}`)).slice(0, 24)

/** Too many failed tries from this address, as an answer; else the address (hashed) and `strike`, which counts one more. */
async function brake(request, env, store, cors, now) {
  // The optional Cloudflare Rate Limiting binding is a coarse brake on any traffic from one address; the stored
  // counters below are the ones that count failures over ten minutes.
  const ip = await who(request)
  if (env.ACCOUNT_LIMITER && typeof env.ACCOUNT_LIMITER.limit === 'function' && !(await env.ACCOUNT_LIMITER.limit({ key: ip })).success) return { refused: tooMany(cors, 60) }
  const failKey = `rl:fail:${ip}`
  const failed = await store.count(failKey, failWindow, now)
  if (failed.n >= maxFailures) return { refused: tooMany(cors, Math.ceil(failWindow - (now - failed.start) / 1000)) }
  return { ip, strike: () => store.bump(failKey, failWindow, now) }
}

/** For another route that only an account may use: the answer to refuse with, or who asked. Failed tries count towards the
 *  same limit as the account routes', so it is no way round it. */
export async function accountAuth(request, env, id, cors, now = Date.now()) {
  const store = storeFor(env)
  if (!store) return { refused: reply(501, 'Accounts need a D1 database bound as ACCOUNTS. See web/proxy/README.md.', cors) }
  const { refused, ip, strike } = await brake(request, env, store, cors, now)
  if (refused) return { refused }
  const auth = bearer(request)
  const record = auth ? await store.account(id) : null
  if (!record || !(await owns(record, auth))) {
    await strike()
    return { refused: auth ? notFound(cors) : reply(401, 'Send the account key as an Authorization: Bearer header.', cors) }
  }
  return { who: ip }
}

// MARK: Routes

export async function handleAccount(request, env, now = Date.now()) {
  const origin = request.headers.get('Origin')
  const allowed = parseList(env.ALLOWED_ORIGINS)
  const cors = accountCorsHeaders(origin, allowed)

  // A browser page that isn't listed is refused outright (the apps send no Origin).
  if (origin && !originAllowed(origin, allowed)) return reply(403, 'This page isn’t allowed to use this server. Add its address to ALLOWED_ORIGINS.', cors)
  if (request.method === 'OPTIONS') return noContent(cors)
  if (!['GET', 'POST', 'PUT', 'DELETE'].includes(request.method)) return reply(405, 'Use GET, POST, PUT or DELETE.', { ...cors, Allow: 'GET, POST, PUT, DELETE, OPTIONS' })

  const url = new URL(request.url)
  const [, , id = '', section, extra] = url.pathname.split('/')
  if (!idPattern.test(id) || extra !== undefined || (section !== undefined && !sectionPattern.test(section))) return reply(404, 'Not found.', cors)
  if (request.method === 'POST' && section !== undefined) return reply(405, 'Create an account with POST /account/<id>.', cors)

  const store = storeFor(env)
  if (!store) return reply(501, 'Accounts need a D1 database bound as ACCOUNTS. See web/proxy/README.md.', cors)

  const { refused, ip, strike } = await brake(request, env, store, cors, now)
  if (refused) return refused

  const auth = bearer(request)
  if (!auth) {
    await strike()
    return reply(401, 'Send the account key as an Authorization: Bearer header.', cors)
  }

  const record = await store.account(id)

  if (request.method === 'POST') {
    if (record) {
      // Someone who sent the right key already has this account: say so, so Create Account picks another number.
      if (await owns(record, auth)) return reply(409, 'That account already exists.', cors)
      await strike()
      return notFound(cors)
    }
    const createKey = `rl:new:${ip}`
    const made = await store.count(createKey, createWindow, now)
    if (made.n >= maxCreates) return tooMany(cors, Math.ceil(createWindow - (now - made.start) / 1000))
    const createdAt = new Date(now).toISOString().replace(/\.\d{3}Z$/, 'Z')
    // Another device took the number between the read above and here: the same answer as above.
    if (!(await store.createAccount(id, { authHash: await sha256hex(auth), createdAt }))) return reply(409, 'That account already exists.', cors)
    await store.bump(createKey, createWindow, now)
    return json(201, { createdAt }, cors)
  }

  if (!record || !(await owns(record, auth))) {
    await strike()
    return notFound(cors)
  }

  // Only now, with the key proven: an account still in KV moves into the database. A very big one takes a few requests.
  if (!(await store.ready(id, record))) return reply(503, 'Moving this account to the new storage. Try again in a moment.', cors, { 'Retry-After': '2' })

  if (section === undefined) {
    if (request.method === 'DELETE') {
      await store.deleteAccount(id)
      return noContent(cors)
    }
    if (request.method !== 'GET') return reply(405, 'Use GET or DELETE on an account.', cors)
    const sections = {}
    for (const { name, rev, updatedAt, size } of await store.sections(id)) sections[name] = { rev, updatedAt, size }
    return json(200, { createdAt: record.createdAt, sections }, cors)
  }

  if (request.method === 'GET') {
    const stored = await store.section(id, section)
    return stored ? json(200, stored, cors) : noContent(cors)
  }
  if (request.method === 'DELETE') {
    await store.deleteSection(id, section)
    return noContent(cors)
  }

  // PUT { rev, blob }: the same compare-then-write as Marquee Sync, per section.
  const tooBig = 'That is more than a section can hold (256 KB).'
  if (Number(request.headers.get('Content-Length')) > maxBlob + 1024) return reply(413, tooBig, cors)
  const text = await request.text()
  if (text.length > maxBlob + 1024) return reply(413, tooBig, cors)
  let body
  try {
    body = JSON.parse(text)
  } catch {
    body = null
  }
  if (!body || typeof body !== 'object' || !Number.isInteger(body.rev) || body.rev < 0 || typeof body.blob !== 'string' || !body.blob) return reply(400, 'Send JSON like {"rev": 0, "blob": "…"}.', cors)
  if (body.blob.length > maxBlob) return reply(413, tooBig, cors)

  const updatedAt = new Date(now).toISOString().replace(/\.\d{3}Z$/, 'Z')
  const result = await store.write(id, section, body.rev, body.blob, updatedAt)
  if (result.full) return reply(413, 'This account holds as many sections as it can.', cors)
  if (result.conflict !== undefined) return json(409, result.conflict ?? { rev: 0, blob: null, updatedAt: null }, cors)
  return json(200, { rev: result.rev }, cors)
}

async function owns(record, auth) {
  return typeof record.authHash === 'string' && tokenMatches(await sha256hex(auth), record.authHash)
}

/** Every section key of an account in KV, with the metadata each was written with. */
export async function listKeys(kv, id) {
  const prefix = `${recordKey(id)}:`
  const keys = []
  let cursor
  for (let page = 0; page < 20; page++) {
    const result = await kv.list({ prefix, cursor })
    keys.push(...result.keys)
    if (result.list_complete) break
    cursor = result.cursor
  }
  return keys
}

export async function deleteAll(kv, id) {
  for (const key of await listKeys(kv, id)) await kv.delete(key.name)
  await kv.delete(recordKey(id))
}
