import { existsSync, readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { defaultSettings } from '../../lib/store/settings'
import { resolveTitleFace, resolveTypeface, typefaceIds } from '../../lib/typeface'
import { backupFormat, parseBackup } from './backup'

const web = new URL('../../../', import.meta.url).pathname
const tokens = readFileSync(`${web}src/styles/tokens.css`, 'utf8')
const fontsCss = readFileSync(`${web}src/styles/fonts.css`, 'utf8')

describe('Typefaces', () => {
  it('prefers Neue Montreal with Inter as fallback and keeps Ioskeley Mono for codes', () => {
    expect(defaultSettings.font).toBe('inter')
    expect(defaultSettings.titleFont).toBe('text')
    expect([...typefaceIds]).toEqual(['inter'])
    expect(tokens).toContain('--font: "PP Neue Montreal", "Neue Montreal", "Inter Variable", "Inter Fallback"')
    expect(tokens).toContain('--font-mono: "Ioskeley Mono"')
    expect(fontsCss).toContain('font-family: "Inter Variable"')
    expect(fontsCss).toContain('font-family: "Inter Fallback"')
    expect(fontsCss).toContain('font-family: "Ioskeley Mono"')
    expect(existsSync(`${web}public/fonts/OFL-Inter.txt`)).toBe(true)
    expect(existsSync(`${web}public/fonts/OFL-Ioskeley-Mono.txt`)).toBe(true)
  })

  it('normalizes legacy saved font and titleFont values to Inter / text cleanly', () => {
    for (const saved of ['inter', 'geist', 'system', 'ioskeley', 'mono', 'comic-sans', undefined]) {
      expect(resolveTypeface(saved)).toBe('inter')
      expect(resolveTitleFace(saved)).toBe('text')
    }
    const backup = parseBackup(JSON.stringify({ format: backupFormat, version: 1, settings: { font: 'geist', titleFont: 'specialGothic', autoplayNext: false } }))
    expect(backup).toMatchObject({ ok: true, settings: { font: 'inter', titleFont: 'text', autoplayNext: false }, skipped: [] })
  })
})
