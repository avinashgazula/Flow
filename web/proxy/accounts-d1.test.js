import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import worker from './worker.js'
import { maxSections } from './account.js'
import { movePerRequest } from './accounts-d1.js'
import { fakeD1, fakeKV } from './test-stores.js'

// The test vector in docs/SYNC.md (account number 0123 4567 8901 2345).
const id = '6b91a0a5eaaedba1be38e16c44719d9d'
const auth = 'krsalCjaziq29vmpL5N-9mFSKKxHw9Gh6kBIXzMtEVs'
const wrong = 'x'.repeat(43)
const origins = { ALLOWED_ORIGINS: 'https://flow.example.com' }

const call = (method, env, { path = `/account/${id}`, body, bearer = auth } = {}) => {
  const headers = { 'CF-Connecting-IP': '203.0.113.7', Authorization: `Bearer ${bearer}` }
  if (body !== undefined) headers['Content-Type'] = 'application/json'
  return worker.fetch(new Request(`https://proxy.example.com${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) }), env)
}
const put = (env, section, rev, blob = 'ciphertext') => call('PUT', env, { path: `/account/${id}/${section}`, body: { rev, blob } })
const get = (env, section) => call('GET', env, { path: `/account/${id}${section ? `/${section}` : ''}` })

/** An account made and written to while the Worker had only KV, then the same KV with a database added. */
async function accountInKV(sections = { settings: 2, lists: 1, 'history-2026-10': 3 }) {
  const kv = fakeKV()
  const before = { ...origins, SYNC: kv }
  expect((await call('POST', before)).status).toBe(201)
  for (const [name, writes] of Object.entries(sections)) {
    for (let rev = 0; rev < writes; rev++) expect((await put(before, name, rev, `${name}-${rev + 1}`)).status).toBe(200)
  }
  return { kv, before, after: { ...origins, SYNC: kv, ACCOUNTS: fakeD1() } }
}

let log
beforeEach(() => {
  log = vi.spyOn(console, 'log').mockImplementation(() => {})
})
afterEach(() => log.mockRestore())

describe('Marquee Accounts in D1: moving from KV', () => {
  it('moves an account the first time its key is proven, with every section and rev, and stops reading KV', async () => {
    const { kv, before, after } = await accountInKV()
    const listed = await (await get(before)).json()

    const moved = await get(after)
    expect(moved.status).toBe(200)
    expect(await moved.json()).toEqual(listed)
    expect(after.ACCOUNTS.rows('SELECT moved FROM accounts WHERE id = ?', id)).toEqual([{ moved: 1 }])
    expect(after.ACCOUNTS.rows('SELECT name, rev, blob FROM sections ORDER BY name')).toEqual([
      { name: 'history-2026-10', rev: 3, blob: 'history-2026-10-3' },
      { name: 'lists', rev: 1, blob: 'lists-1' },
      { name: 'settings', rev: 2, blob: 'settings-2' },
    ])

    kv.get.mockClear()
    kv.list.mockClear()
    expect(await (await get(after, 'settings')).json()).toMatchObject({ rev: 2, blob: 'settings-2' })
    expect(await (await put(after, 'settings', 2, 'newer')).json()).toEqual({ rev: 3 })
    expect(kv.get).not.toHaveBeenCalled()
    expect(kv.list).not.toHaveBeenCalled()
    // KV keeps its copy as it was, as a backup.
    expect(JSON.parse(kv.data.get(`acct:${id}:settings`).value)).toMatchObject({ rev: 2, blob: 'settings-2' })
  })

  it('moves nothing for a wrong key, and still answers the same 404', async () => {
    const { after } = await accountInKV()
    expect((await call('GET', after, { bearer: wrong })).status).toBe(404)
    expect(after.ACCOUNTS.rows('SELECT id FROM accounts')).toEqual([])
    expect(after.ACCOUNTS.rows('SELECT name FROM sections')).toEqual([])
  })

  it('refuses to make an account over one that is still in KV', async () => {
    const { after } = await accountInKV()
    expect((await call('POST', after)).status).toBe(409)
    expect((await call('POST', after, { bearer: wrong })).status).toBe(404)
  })

  it('moves a big account over a few requests, answering 503 with Retry-After until it is all there', async () => {
    const sections = Object.fromEntries(Array.from({ length: movePerRequest * 2 + 10 }, (_, i) => [`history-${String(i).padStart(3, '0')}`, 1]))
    const { after } = await accountInKV(sections)

    after.ACCOUNTS.statements = 0
    const first = await get(after)
    expect(first.status).toBe(503)
    expect(first.headers.get('Retry-After')).toBe('2')
    // Within what a free-plan Worker may run in one request.
    expect(after.ACCOUNTS.statements).toBeLessThan(50)
    // A write waits too (and moves the next part), so nothing lands while some sections are still in KV.
    expect((await put(after, 'settings', 0)).status).toBe(503)
    expect(after.ACCOUNTS.rows('SELECT name FROM sections WHERE name = ?', 'settings')).toEqual([])

    const last = await get(after)
    expect(last.status).toBe(200)
    expect(Object.keys((await last.json()).sections)).toHaveLength(movePerRequest * 2 + 10)
    expect((await put(after, 'settings', 0)).status).toBe(200)
  })

  it('keeps a deleted account deleted, even if KV still shows the old copy', async () => {
    const { kv, after } = await accountInKV()
    const record = kv.data.get(`acct:${id}`)
    expect((await get(after)).status).toBe(200)
    expect((await call('DELETE', after)).status).toBe(204)
    expect([...kv.data.keys()].filter((k) => k.startsWith('acct:'))).toEqual([])

    // KV can lag a delete by a minute somewhere else: the database's record of the deletion wins.
    kv.data.set(`acct:${id}`, record)
    expect((await get(after)).status).toBe(404)
    expect((await put(after, 'settings', 2)).status).toBe(404)
  })
})

describe('Marquee Accounts in D1: writing', () => {
  const fresh = async () => {
    const env = { ...origins, ACCOUNTS: fakeD1() }
    expect((await call('POST', env)).status).toBe(201)
    return env
  }

  it('lets only one of two devices that write on the same rev at the same time win', async () => {
    const env = await fresh()
    await put(env, 'lists', 0)
    const answers = await Promise.all([put(env, 'lists', 1, 'phone'), put(env, 'lists', 1, 'tv')])
    expect(answers.map((r) => r.status).sort()).toEqual([200, 409])
    const stored = await (await get(env, 'lists')).json()
    expect(stored.rev).toBe(2)
    expect((await answers.find((r) => r.status === 409).json()).blob).toBe(stored.blob)
  })

  it('lets only one of two first writes of a section win', async () => {
    const env = await fresh()
    const answers = await Promise.all([put(env, 'progress', 0, 'phone'), put(env, 'progress', 0, 'tv')])
    expect(answers.map((r) => r.status).sort()).toEqual([200, 409])
  })

  it('holds an account to its number of sections, but still lets it change the ones it has', async () => {
    const env = await fresh()
    for (let i = 0; i < maxSections; i++) env.ACCOUNTS.sqlite.prepare("INSERT INTO sections (account, name, rev, updated_at, size, blob) VALUES (?, ?, 1, '2026-11-01T00:00:00Z', 1, 'x')").run(id, `s${i}`)
    expect((await put(env, 'one-more', 0)).status).toBe(413)
    expect((await put(env, 's0', 1, 'changed')).status).toBe(200)
  })

  it('lets a deleted account’s number be made again, empty', async () => {
    const env = await fresh()
    await put(env, 'lists', 0)
    expect((await call('DELETE', env)).status).toBe(204)
    expect((await call('POST', env)).status).toBe(201)
    expect((await (await get(env)).json()).sections).toEqual({})
  })

  it('makes its tables once and needs no KV', async () => {
    const env = await fresh()
    expect(env.SYNC).toBeUndefined()
    const batches = env.ACCOUNTS.batch.mock.calls.length
    await get(env)
    await put(env, 'lists', 0)
    expect(env.ACCOUNTS.batch.mock.calls.length).toBe(batches)
  })
})
