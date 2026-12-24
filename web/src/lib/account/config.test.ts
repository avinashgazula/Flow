import { afterEach, describe, expect, it, vi } from 'vitest'
import { hasBase, loadBase, loadConfig, saveBase, saveConfig, saveTypedServer, typedServer } from './config'
import { emptyState } from './wire'

/** A browser's storage, or one that refuses everything, as Safari's does with cookies blocked. */
function storage(refuses = false) {
  const kept = new Map<string, string>()
  const guard = <T,>(value: () => T): T => {
    if (refuses) throw new DOMException('The operation is insecure.', 'SecurityError')
    return value()
  }
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => guard(() => kept.get(key) ?? null),
    setItem: (key: string, value: string) => guard(() => void kept.set(key, value)),
    removeItem: (key: string) => guard(() => void kept.delete(key)),
  })
  return kept
}

const account = { number: '0000', server: 'https://sync.test', revs: { a: 1 }, hashes: {}, metas: {} }

afterEach(() => vi.unstubAllGlobals())

describe('what an account keeps in the browser', () => {
  it('comes back as it was, and goes', () => {
    storage()
    expect(loadConfig()).toBeNull()
    expect(hasBase()).toBe(false)
    saveConfig(account as never)
    saveBase(emptyState())
    saveTypedServer('https://mine.test')
    expect(loadConfig()).toEqual(account)
    expect(hasBase()).toBe(true)
    expect(loadBase()).toEqual(emptyState())
    expect(typedServer()).toBe('https://mine.test')
    saveTypedServer('')
    expect(typedServer()).toBe('')
  })

  it('that can’t be read is treated as no account', () => {
    const kept = storage()
    saveConfig(account as never)
    saveBase(emptyState())
    for (const bad of ['{', '7', '{"number":5}']) {
      for (const key of kept.keys()) kept.set(key, bad)
      expect(loadConfig(), bad).toBeNull()
    }
    for (const key of kept.keys()) kept.set(key, '{')
    expect(loadBase()).toEqual(emptyState())
  })

  it('never stops the site when the browser refuses to keep anything', () => {
    storage(true)
    expect(loadConfig()).toBeNull()
    expect(loadBase()).toEqual(emptyState())
    expect(hasBase()).toBe(false)
    expect(typedServer()).toBe('')
    expect(() => {
      saveBase(emptyState())
      saveTypedServer('https://mine.test')
      saveTypedServer('')
    }).not.toThrow()
  })
})
