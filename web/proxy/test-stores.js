// Stand-ins for the Worker's storage bindings, for the account and sync tests.
import { DatabaseSync } from 'node:sqlite'
import { vi } from 'vitest'

/** A stand-in for a KV namespace: strings and metadata in a map, with list and expiry. */
export function fakeKV() {
  const data = new Map()
  return {
    data,
    get: vi.fn(async (key) => data.get(key)?.value ?? null),
    put: vi.fn(async (key, value, options = {}) => void data.set(key, { value, metadata: options.metadata, ttl: options.expirationTtl })),
    delete: vi.fn(async (key) => void data.delete(key)),
    list: vi.fn(async ({ prefix = '' } = {}) => ({ keys: [...data.entries()].filter(([k]) => k.startsWith(prefix)).map(([name, v]) => ({ name, metadata: v.metadata })), list_complete: true })),
  }
}

/** A stand-in for a D1 database: real SQLite in memory behind D1's prepare/bind/first/all/run/batch. `statements`
 *  counts what ran, a batch counting each of its statements, so a test can hold a request to the free plan's 50. */
export function fakeD1() {
  const sqlite = new DatabaseSync(':memory:')
  const plain = (row) => (row ? { ...row } : null)
  const db = {
    sqlite,
    statements: 0,
    rows: (text, ...values) => sqlite.prepare(text).all(...values).map(plain),
    prepare(text) {
      const statement = (values) => ({
        bind: (...more) => statement(more),
        // Runs it the way batch() reports it: rows for a read, changes for a write.
        exec() {
          db.statements++
          const prepared = sqlite.prepare(text)
          if (/^\s*(SELECT|WITH)\b/i.test(text)) return { results: prepared.all(...values).map(plain), success: true, meta: { changes: 0 } }
          const { changes } = prepared.run(...values)
          return { results: [], success: true, meta: { changes: Number(changes) } }
        },
        first: async (column) => {
          db.statements++
          const row = plain(sqlite.prepare(text).get(...values))
          return row && column ? row[column] : row
        },
        all: async () => statement(values).exec(),
        run: async () => statement(values).exec(),
      })
      return statement([])
    },
    // A batch is one transaction, as in D1.
    batch: vi.fn(async (statements) => {
      sqlite.exec('BEGIN')
      try {
        const results = statements.map((s) => s.exec())
        sqlite.exec('COMMIT')
        return results
      } catch (error) {
        sqlite.exec('ROLLBACK')
        throw error
      }
    }),
  }
  return db
}
