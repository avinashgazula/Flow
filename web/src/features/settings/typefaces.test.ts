import { existsSync, readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { defaultSettings } from '../../lib/store/settings'
import { resolveTitleFace, resolveTypeface, typefaceIds } from '../../lib/typeface'
import { backupFormat, parseBackup } from './backup'

const web = new URL('../../../', import.meta.url).pathname
const tokens = readFileSync(`${web}src/styles/tokens.css`, 'utf8')
const fontsCss = readFileSync(`${web}src/styles/fonts.css`, 'utf8')

describe('Typefaces', () => {
  it('is set in Bricolage Grotesque and keeps Ioskeley Mono for codes', () => {
    expect(defaultSettings.font).toBe('inter')
    expect(defaultSettings.titleFont).toBe('text')
    expect([...typefaceIds]).toEqual(['inter'])
    expect(tokens).toContain('--font: "Bricolage Grotesque", "Bricolage Fallback"')
    expect(tokens).toContain('--font-mono: "Ioskeley Mono"')
    expect(fontsCss).toContain('font-family: "Bricolage Grotesque"')
    expect(fontsCss).toContain('font-family: "Bricolage Fallback"')
    expect(fontsCss).toContain('font-family: "Ioskeley Mono"')
    for (const file of ['bricolage-grotesque-v1-latin.woff2', 'bricolage-grotesque-v1-latin-ext.woff2', 'OFL-Bricolage-Grotesque.txt']) {
      expect(existsSync(`${web}public/fonts/${file}`), file).toBe(true)
    }
    expect(existsSync(`${web}public/fonts/OFL-Ioskeley-Mono.txt`)).toBe(true)
  })

  it('normalizes legacy saved font and titleFont values to the default cleanly', () => {
    for (const saved of ['inter', 'geist', 'system', 'ioskeley', 'mono', 'comic-sans', undefined]) {
      expect(resolveTypeface(saved)).toBe('inter')
      expect(resolveTitleFace(saved)).toBe('text')
    }
    const backup = parseBackup(JSON.stringify({ format: backupFormat, version: 1, settings: { font: 'geist', titleFont: 'specialGothic', autoplayNext: false } }))
    expect(backup).toMatchObject({ ok: true, settings: { font: 'inter', titleFont: 'text', autoplayNext: false }, skipped: [] })
  })
})
