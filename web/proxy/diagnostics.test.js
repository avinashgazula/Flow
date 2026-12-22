import { beforeEach, describe, expect, it, vi } from 'vitest'
import { maxFailures } from './account.js'
import { keepDays, maxReport, maxReports } from './diagnostics.js'
import { fakeD1, fakeKV } from './test-stores.js'
import worker from './worker.js'

// The test vector in docs/SYNC.md.
const id = '6b91a0a5eaaedba1be38e16c44719d9d'
const auth = 'krsalCjaziq29vmpL5N-9mFSKKxHw9Gh6kBIXzMtEVs'
const report = { v: 1, install: '0f0e0d0c-0b0a-4908-8706-050403020100', platform: 'tvOS', build: '1.0.0 (64)', events: [{ t: 1, k: 'crash' }, { t: 2, k: 'hang' }] }

let env
const send = (body, { method = 'POST', bearer = auth, to = id, headers = {}, ip = '203.0.113.7' } = {}) =>
  worker.fetch(new Request(`https://proxy.example/diagnostics/${to}`, {
    method,
    headers: { 'CF-Connecting-IP': ip, ...(bearer ? { Authorization: `Bearer ${bearer}` } : {}), ...headers },
    body: method === 'POST' ? (typeof body === 'string' ? body : JSON.stringify(body)) : undefined,
  }), env)
const rows = () => env.ACCOUNTS.rows('SELECT * FROM reports ORDER BY id')

beforeEach(async () => {
  vi.useRealTimers()
  vi.spyOn(console, 'log').mockImplementation(() => {})
  env = { ACCOUNTS: fakeD1(), ALLOWED_ORIGINS: 'https://flow.example.com' }
  await worker.fetch(new Request(`https://proxy.example/account/${id}`, { method: 'POST', headers: { Authorization: `Bearer ${auth}`, 'CF-Connecting-IP': '203.0.113.7' } }), env)
})

describe('diagnostics', () => {
  it('keeps a report from an account, without saying whose it was', async () => {
    expect((await send(report)).status).toBe(204)
    expect(rows()).toMatchObject([{ install: report.install, platform: 'tvOS', build: '1.0.0 (64)', crashes: 1, events: 2, body: JSON.stringify(report) }])
    expect(JSON.stringify(rows())).not.toContain(id)
    expect(console.log.mock.calls.flat().join(' ')).not.toContain(id)
  })

  it('turns away anyone without an account, and counts the tries with the account routes’', async () => {
    expect((await send(report, { bearer: null })).status).toBe(401)
    expect((await send(report, { bearer: 'wrong' })).status).toBe(404)
    expect((await send(report, { to: 'f'.repeat(32) })).status).toBe(404)
    for (let i = 3; i < maxFailures; i++) await send(report, { bearer: 'wrong' })
    expect((await send(report)).status).toBe(429)
    expect((await worker.fetch(new Request(`https://proxy.example/account/${id}`, { headers: { Authorization: `Bearer ${auth}`, 'CF-Connecting-IP': '203.0.113.7' } }), env)).status).toBe(429)
  })

  it('never gives reports back, and refuses web pages', async () => {
    await send(report)
    expect((await send(null, { method: 'GET' })).status).toBe(405)
    expect((await send(report, { headers: { Origin: 'https://evil.example.org' } })).status).toBe(403)
  })

  it('takes them from Marquee’s own page, which has to ask first', async () => {
    const page = { Origin: 'https://flow.example.com' }
    const asked = await worker.fetch(new Request(`https://proxy.example/diagnostics/${id}`, { method: 'OPTIONS', headers: page }), env)
    expect(asked.status).toBe(204)
    expect(asked.headers.get('Access-Control-Allow-Origin')).toBe(page.Origin)
    expect(asked.headers.get('Access-Control-Allow-Headers')).toContain('Authorization')
    expect((await send({ ...report, platform: 'web' }, { headers: page })).status).toBe(204)
    expect(rows()).toMatchObject([{ platform: 'web' }])
    expect((await send(report, { headers: page, bearer: null })).status).toBe(401)
  })

  it('refuses what is not a report, or is too big', async () => {
    for (const bad of ['{', '[]', '{"v":2}', { ...report, install: 'me@example.com' }, { ...report, events: 'x' }]) expect((await send(bad)).status).toBe(400)
    expect((await send({ ...report, events: ['x'.repeat(maxReport)] })).status).toBe(413)
  })

  it('stops an address that sends too many, and forgets old ones', async () => {
    vi.useFakeTimers({ now: Date.parse('2026-12-01T00:00:00Z'), toFake: ['Date'] })
    for (let i = 0; i < maxReports; i++) expect((await send(report)).status).toBe(204)
    expect((await send(report)).status).toBe(429)
    expect((await send(report, { ip: '203.0.113.8' })).status).toBe(204)
    vi.setSystemTime(Date.now() + (keepDays + 1) * 86_400_000)
    expect((await send(report)).status).toBe(204)
    expect(rows()).toHaveLength(1)
  })

  it('needs the database', async () => {
    env = { SYNC: fakeKV() }
    expect((await send(report)).status).toBe(501)
  })
})
