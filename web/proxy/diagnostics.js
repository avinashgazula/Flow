// Diagnostics from the apps and the website: crashes, hangs, dropped frames and playback trouble, sent only where Share
// Diagnostics is on. Kept in the D1 database bound as ACCOUNTS, for the owner of the Worker to read with
// scripts/diagnostics.sh. There is no route that reads them back. What a report holds is in docs/DIAGNOSTICS.md.
//
//   POST  /diagnostics/<account id>     one report, as JSON
//
// The account proves the sender is someone this server knows, as on the account routes, and that is all it is for: the
// report is stored without it, under a random install id the app made up.

import { accountAuth, reply } from './account.js'
import { d1Store } from './accounts-d1.js'
import { accountCorsHeaders, originAllowed, parseList } from './match.js'

/** The biggest report accepted, in characters. The apps split what they have into pieces well under it. */
export const maxReport = 128 * 1024
/** Reports an address may send in `reportWindow` seconds. */
export const maxReports = 60
export const reportWindow = 3600
/** How long reports are kept, and how many at most: the oldest go first. */
export const keepDays = 30
export const maxRows = 5000

const idPattern = /^[0-9a-f]{32}$/
const word = (value, max) => (typeof value === 'string' ? value.replace(/[^\w .,()-]/g, '').slice(0, max) : '')

export const isDiagnosticsPath = (pathname) => pathname.startsWith('/diagnostics/')

const schema = [
  'CREATE TABLE IF NOT EXISTS reports (id INTEGER PRIMARY KEY AUTOINCREMENT, received INTEGER NOT NULL, install TEXT NOT NULL, platform TEXT NOT NULL, build TEXT NOT NULL, crashes INTEGER NOT NULL, events INTEGER NOT NULL, body TEXT NOT NULL)',
  'CREATE INDEX IF NOT EXISTS reports_by_time ON reports (received)',
]
const made = new WeakSet()

export async function handleDiagnostics(request, env, now = Date.now()) {
  const cors = accountCorsHeaders(request.headers.get('Origin'), parseList(env.ALLOWED_ORIGINS))
  // The apps send no Origin; of web pages, only Marquee's own.
  const origin = request.headers.get('Origin')
  if (origin && !originAllowed(origin, parseList(env.ALLOWED_ORIGINS))) return reply(403, 'This page isn’t allowed to use this server. Add its address to ALLOWED_ORIGINS.', cors)
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors })
  if (request.method !== 'POST') return reply(405, 'Use POST.', { ...cors, Allow: 'POST, OPTIONS' })
  const id = new URL(request.url).pathname.slice('/diagnostics/'.length)
  if (!idPattern.test(id)) return reply(404, 'Not found.', cors)
  const db = env.ACCOUNTS
  if (!db || typeof db.prepare !== 'function') return reply(501, 'Diagnostics need a D1 database bound as ACCOUNTS. See web/proxy/README.md.', cors)

  const { refused, who } = await accountAuth(request, env, id, cors, now)
  if (refused) return refused

  const store = d1Store(db)
  const counter = `rl:diag:${who}`
  const sent = await store.count(counter, reportWindow, now)
  if (sent.n >= maxReports) return reply(429, 'That is enough reports for now.', cors, { 'Retry-After': String(Math.ceil(reportWindow - (now - sent.start) / 1000)) })

  if (Number(request.headers.get('Content-Length')) > maxReport) return reply(413, 'That report is too big.', cors)
  const text = await request.text()
  if (text.length > maxReport) return reply(413, 'That report is too big.', cors)
  let body = null
  try {
    body = JSON.parse(text)
  } catch {
    // Answered below.
  }
  if (!body || body.v !== 1 || !Array.isArray(body.events) || !/^[0-9a-fA-F-]{8,40}$/.test(body.install ?? '')) return reply(400, 'That is not a diagnostics report.', cors)

  if (!made.has(db)) {
    await db.batch(schema.map((sql) => db.prepare(sql)))
    made.add(db)
  }
  await store.bump(counter, reportWindow, now)
  const crashes = body.events.filter((e) => e?.k === 'crash').length
  await db.batch([
    db.prepare('INSERT INTO reports (received, install, platform, build, crashes, events, body) VALUES (?, ?, ?, ?, ?, ?, ?)')
      .bind(now, body.install, word(body.platform, 20), word(body.build, 40), crashes, body.events.length, text),
    db.prepare('DELETE FROM reports WHERE received < ?').bind(now - keepDays * 86_400_000),
    db.prepare('DELETE FROM reports WHERE id <= (SELECT MAX(id) FROM reports) - ?').bind(maxRows),
  ])
  return new Response(null, { status: 204, headers: { ...cors, 'Cache-Control': 'no-store' } })
}
