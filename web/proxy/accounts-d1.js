// Marquee Accounts in a D1 database (bound as ACCOUNTS): the same routes as KV, with the revision checked in the same
// statement as the write, so two devices can't both win. account.js decides which store a request uses.
//
// The tables are made on first use, so setting up needs no migration step. An account that is still in the KV
// namespace bound as SYNC moves here the first time one of its devices proves its key: its record and every section
// are copied with their revs, and from then on KV isn't read for it again. KV keeps its copy as a backup until the
// account is deleted.

import { deleteAll, listKeys, maxSections, readJSON, recordKey } from './account.js'

/** Sections copied per request while an account moves. A Worker on the free plan may run 50 queries a request. */
export const movePerRequest = 64
/** Rows per INSERT while moving: D1 binds at most 100 values a statement, and a section row has six. */
const rowsPerInsert = 16
/** Characters of ciphertext per INSERT while moving, so one statement stays small. */
const charsPerInsert = 1_000_000

const schema = [
  // `deleted` keeps a deleted account's id, so its old KV copy can't bring it back; `moved` is 0 while sections are
  // still being copied from KV.
  'CREATE TABLE IF NOT EXISTS accounts (id TEXT PRIMARY KEY, auth_hash TEXT, created_at TEXT NOT NULL, moved INTEGER NOT NULL DEFAULT 1, deleted INTEGER NOT NULL DEFAULT 0)',
  // The blob comes last, so listing an account's sections doesn't read the ciphertext.
  'CREATE TABLE IF NOT EXISTS sections (account TEXT NOT NULL, name TEXT NOT NULL, rev INTEGER NOT NULL, updated_at TEXT NOT NULL, size INTEGER NOT NULL, blob TEXT NOT NULL, PRIMARY KEY (account, name))',
  'CREATE TABLE IF NOT EXISTS counters (key TEXT PRIMARY KEY, n INTEGER NOT NULL, start INTEGER NOT NULL, expires INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS counters_by_expiry ON counters (expires)',
]

/** Once per database per Worker instance. A failure isn't remembered, so the next request tries again. */
const made = new WeakMap()
function ensureSchema(db) {
  let ready = made.get(db)
  if (!ready) {
    ready = db.batch(schema.map((sql) => db.prepare(sql))).catch((error) => {
      made.delete(db)
      throw error
    })
    made.set(db, ready)
  }
  return ready
}

const changes = (result) => result?.meta?.changes ?? 0

export function d1Store(db, kv) {
  const sql = async (text, ...values) => {
    await ensureSchema(db)
    return db.prepare(text).bind(...values)
  }
  const section = async (id, name) => {
    const row = await (await sql('SELECT rev, blob, updated_at FROM sections WHERE account = ? AND name = ?', id, name)).first()
    return row ? { rev: row.rev, blob: row.blob, updatedAt: row.updated_at } : null
  }

  return {
    /** The account's record, from the database, or from KV when it hasn't moved yet. Reads only: nothing is copied
     *  until the caller has proven the key. */
    async account(id) {
      const row = await (await sql('SELECT auth_hash, created_at, moved, deleted FROM accounts WHERE id = ?', id)).first()
      if (row) return row.deleted ? null : { authHash: row.auth_hash, createdAt: row.created_at, moved: row.moved === 1 }
      if (!kv) return null
      const old = await readJSON(kv, recordKey(id))
      return old && typeof old.authHash === 'string' ? { authHash: old.authHash, createdAt: old.createdAt, moved: false } : null
    },

    /** Copies what's left of an account from KV. True once it is all here. */
    async ready(id, record) {
      if (record.moved !== false) return true
      await (await sql('INSERT INTO accounts (id, auth_hash, created_at, moved) VALUES (?, ?, ?, 0) ON CONFLICT (id) DO NOTHING', id, record.authHash, record.createdAt)).run()
      const have = new Set(((await (await sql('SELECT name FROM sections WHERE account = ?', id)).all()).results ?? []).map((row) => row.name))
      const prefix = `${recordKey(id)}:`
      const left = (await listKeys(kv, id)).map((key) => key.name.slice(prefix.length)).filter((name) => !have.has(name))
      const now = left.slice(0, movePerRequest)

      const rows = []
      for (const name of now) {
        const stored = await readJSON(kv, prefix + name)
        // A value KV can't read back is left behind, as the KV store would have answered 204 for it.
        if (stored && typeof stored.blob === 'string' && stored.blob && Number.isInteger(stored.rev) && stored.rev > 0) {
          rows.push([id, name, stored.rev, typeof stored.updatedAt === 'string' ? stored.updatedAt : new Date(0).toISOString(), stored.blob.length, stored.blob])
        }
      }
      // Grouped into a few multi-row INSERTs. OR IGNORE: another device moving the same account at the same moment
      // copies the same values, and a section already written here is newer than KV's.
      const inserts = []
      for (let i = 0; i < rows.length; ) {
        const group = []
        let chars = 0
        while (i < rows.length && group.length < rowsPerInsert && (group.length === 0 || chars + rows[i][5].length <= charsPerInsert)) {
          chars += rows[i][5].length
          group.push(rows[i++])
        }
        inserts.push(db.prepare(`INSERT OR IGNORE INTO sections (account, name, rev, updated_at, size, blob) VALUES ${group.map(() => '(?, ?, ?, ?, ?, ?)').join(', ')}`).bind(...group.flat()))
      }
      // Done when this was the last of them, or when nothing left could be read (it never will be).
      const done = left.length <= movePerRequest || rows.length === 0
      if (done) inserts.push(db.prepare('UPDATE accounts SET moved = 1 WHERE id = ?').bind(id))
      if (inserts.length) await db.batch(inserts)
      return done
    },

    async createAccount(id, record) {
      // A deleted account's number can be made again, as it could in KV.
      const result = await (await sql(
        'INSERT INTO accounts (id, auth_hash, created_at, moved, deleted) VALUES (?, ?, ?, 1, 0) ON CONFLICT (id) DO UPDATE SET auth_hash = excluded.auth_hash, created_at = excluded.created_at, moved = 1, deleted = 0 WHERE accounts.deleted = 1',
        id, record.authHash, record.createdAt,
      )).run()
      return changes(result) === 1
    },

    async sections(id) {
      const { results = [] } = await (await sql('SELECT name, rev, updated_at, size FROM sections WHERE account = ? ORDER BY name', id)).all()
      return results.map((row) => ({ name: row.name, rev: row.rev, updatedAt: row.updated_at, size: row.size }))
    },

    section,

    /** Writes only if the stored rev is still `rev`, in one statement. */
    async write(id, name, rev, blob, updatedAt) {
      const result = rev === 0
        ? await (await sql(
          'INSERT INTO sections (account, name, rev, updated_at, size, blob) SELECT ?, ?, 1, ?, ?, ? WHERE (SELECT COUNT(*) FROM sections WHERE account = ?) < ? ON CONFLICT (account, name) DO NOTHING',
          id, name, updatedAt, blob.length, blob, id, maxSections,
        )).run()
        : await (await sql('UPDATE sections SET rev = rev + 1, updated_at = ?, size = ?, blob = ? WHERE account = ? AND name = ? AND rev = ?', updatedAt, blob.length, blob, id, name, rev)).run()
      if (changes(result) === 1) return { rev: rev + 1 }
      const stored = await section(id, name)
      if (rev === 0 && !stored) return { full: true }
      return { conflict: stored }
    },

    async deleteSection(id, name) {
      await (await sql('DELETE FROM sections WHERE account = ? AND name = ?', id, name)).run()
    },

    async deleteAccount(id) {
      await ensureSchema(db)
      await db.batch([
        db.prepare('DELETE FROM sections WHERE account = ?').bind(id),
        db.prepare('UPDATE accounts SET auth_hash = NULL, deleted = 1 WHERE id = ?').bind(id),
      ])
      // The backup in KV goes too: deleting an account deletes everything it held.
      if (kv) await deleteAll(kv, id)
    },

    // Counters, as in KV but counted atomically. Expired ones are swept whenever one is counted.
    async count(key, window, now) {
      const row = await (await sql('SELECT n, start FROM counters WHERE key = ? AND start > ?', key, now - window * 1000)).first()
      return row ? { n: row.n, start: row.start } : { n: 0, start: now }
    },

    async bump(key, window, now) {
      await ensureSchema(db)
      await db.batch([
        db.prepare('DELETE FROM counters WHERE expires <= ?').bind(now),
        db.prepare('INSERT INTO counters (key, n, start, expires) VALUES (?, 1, ?, ?) ON CONFLICT (key) DO UPDATE SET n = counters.n + 1').bind(key, now, now + window * 1000),
      ])
    },
  }
}
