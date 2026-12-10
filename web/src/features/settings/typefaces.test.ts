import { existsSync, readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { defaultSettings } from '../../lib/store/settings'
import { resolveTitleFace, resolveTypeface, typefaceIds } from '../../lib/typeface'
import { backupFormat, parseBackup } from './backup'
import { typefaces } from './options'

const web = new URL('../../../', import.meta.url).pathname
const html = readFileSync(`${web}index.html`, 'utf8')
const tokens = readFileSync(`${web}src/styles/tokens.css`, 'utf8')
const fontsCss = readFileSync(`${web}src/styles/fonts.css`, 'utf8')

describe('Typefaces', () => {
  it('starts on Inter, with Instrument Sans available under its own name', () => {
    expect(defaultSettings.font).toBe('inter')
    expect(typefaces.find((f) => f.value === 'system')).toMatchObject({ label: 'Instrument Sans' })
  })

  it('are the fifteen the picker offers, in step with the lists the page script and the rules use', () => {
    expect(typefaces.map((f) => f.value)).toEqual([
      'inter', 'system', 'geist', 'manrope',
      'archivo', 'onest', 'hostGrotesk', 'tiktokSans', 'atkinson', 'specialGothic', 'monaSans', 'familjen', 'schibsted', 'zalando',
      'mono',
    ])
    expect([...typefaceIds]).toEqual(typefaces.map((f) => f.value))
    for (const f of typefaces) expect(tokens, f.value).toContain(`[data-font='${f.value}']`)
    // Every face can set the titles too.
    for (const f of typefaces) expect(tokens, f.value).toContain(`:root[data-title-font='${f.value}']`)
    // index.html names every face but System; Inter is the stylesheet and script fallback before first paint.
    for (const f of typefaces.filter((x) => x.value !== 'system')) expect(html, f.value).toContain(`'${f.value}'`)
  })

  it('each web font has a face declaration, a stand-in and its licence beside the files', () => {
    const faces: [string, string][] = [
      ['Inter', 'Inter Variable'], ['Geist', 'Geist Variable'], ['Manrope', 'Manrope Variable'], ['Archivo', 'Archivo Variable'],
      ['Onest', 'Onest Variable'], ['Host Grotesk', 'Host Grotesk Variable'], ['TikTok Sans', 'TikTok Sans Variable'],
      ['Atkinson Hyperlegible Next', 'Atkinson Hyperlegible Next Variable'], ['Special Gothic', 'Special Gothic Variable'],
      ['Mona Sans', 'Mona Sans Variable'], ['Familjen Grotesk', 'Familjen Grotesk Variable'],
      // Schibsted Grotesk's tabular figures are fixed (scripts/build-fonts.py): it loads from src/assets/fonts under its own name.
      ['Schibsted Grotesk', 'Schibsted Grotesk Marquee'], ['Zalando Sans', 'Zalando Sans Variable'],
    ]
    for (const [family, face] of faces) {
      expect(fontsCss).toContain(`font-family: "${face}"`)
      expect(fontsCss).toContain(`font-family: "${family} Fallback"`)
      expect(existsSync(`${web}public/fonts/OFL-${family.replace(/ /g, '-')}.txt`), family).toBe(true)
    }
  })

  it('read a saved value as the face it stands for', () => {
    expect(resolveTypeface('geist')).toBe('geist')
    expect(resolveTypeface('mono')).toBe('mono')
    // An older build saved Ioskeley Mono under this name.
    expect(resolveTypeface('ioskeley')).toBe('mono')
    expect(resolveTypeface('system')).toBe('system')
    expect(resolveTypeface('comic-sans')).toBe('inter')
    expect(resolveTypeface(undefined)).toBe('inter')
    expect(html).toContain("faces.indexOf(f) >= 0 ? f : 'inter'")
    expect(tokens).toContain(":root,\n[data-font='inter'] { --font: var(--face-inter); }")
  })

  it('come back from a backup only when the name is known, with Ioskeley as Mono', () => {
    const read = (font: unknown) => parseBackup(JSON.stringify({ format: backupFormat, version: 1, settings: { font, autoplayNext: false } }))
    expect(read('geist')).toMatchObject({ ok: true, settings: { font: 'geist', autoplayNext: false }, skipped: [] })
    expect(read('ioskeley')).toMatchObject({ ok: true, settings: { font: 'mono' }, skipped: [] })
    expect(read('comic-sans')).toMatchObject({ ok: true, settings: { autoplayNext: false }, skipped: ['font'] })
  })
})

describe('Titles typeface', () => {
  it('follows the text unless chosen, and reads anything unknown as the text', () => {
    expect(defaultSettings.titleFont).toBe('text')
    expect(resolveTitleFace('archivo')).toBe('archivo')
    expect(resolveTitleFace('ioskeley')).toBe('mono')
    expect(resolveTitleFace('comic-sans')).toBe('text')
    expect(resolveTitleFace(undefined)).toBe('text')
  })

  it('is set before first paint, so a title never flashes in the text face', () => {
    expect(html).toContain('dataset.titleFont')
  })

  it('comes back from a backup', () => {
    const read = (titleFont: unknown) => parseBackup(JSON.stringify({ format: backupFormat, version: 1, settings: { titleFont, autoplayNext: false } }))
    expect(read('specialGothic')).toMatchObject({ ok: true, settings: { titleFont: 'specialGothic' }, skipped: [] })
    expect(read('text')).toMatchObject({ ok: true, settings: { titleFont: 'text' }, skipped: [] })
    expect(read('comic-sans')).toMatchObject({ ok: true, skipped: ['titleFont'] })
  })
})

describe('Tabular figures in the fixed faces', () => {
  it('widen only the digits: tnum no longer widens the full stop, the colon or the space', () => {
    // Schibsted Grotesk loads the fixed copy (woff2, whose tables can't be read here without a decoder), not the published one.
    expect(fontsCss).toContain('../assets/fonts/schibsted-grotesk-latin-wght-normal.woff2')
    expect(fontsCss).not.toContain('@fontsource-variable/schibsted-grotesk/')
    expect(existsSync(`${web}src/assets/fonts/schibsted-grotesk-latin-wght-normal.woff2`)).toBe(true)
    // Zalando Sans reserves its name, so it is served as published, and its space comes from a face of its own.
    expect(fontsCss).toContain('@fontsource-variable/zalando-sans/files/')
    expect(tokens).toContain('--face-zalando: "Zalando Sans Space", "Zalando Sans Variable"')
    expect(fontsCss).toMatch(/font-family: "Zalando Sans Space";[^}]*unicode-range: U\+0020;/)
  })
})
