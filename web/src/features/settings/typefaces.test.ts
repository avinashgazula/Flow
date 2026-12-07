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
  it('start on System, which downloads nothing', () => {
    expect(defaultSettings.font).toBe('system')
  })

  it('are the fifteen the picker offers, in step with the lists the page script and the rules use', () => {
    expect(typefaces.map((f) => f.value)).toEqual([
      'system', 'inter', 'geist', 'manrope',
      'archivo', 'onest', 'hostGrotesk', 'tiktokSans', 'atkinson', 'specialGothic', 'monaSans', 'familjen', 'schibsted', 'zalando',
      'mono',
    ])
    expect([...typefaceIds]).toEqual(typefaces.map((f) => f.value))
    for (const f of typefaces) expect(tokens, f.value).toContain(`[data-font='${f.value}']`)
    // Every face can set the titles too.
    for (const f of typefaces) expect(tokens, f.value).toContain(`:root[data-title-font='${f.value}']`)
    // index.html names every face but System (the fallback) when it sets data-font before first paint.
    for (const f of typefaces.filter((x) => x.value !== 'system')) expect(html, f.value).toContain(`'${f.value}'`)
  })

  it('each web font has a face declaration, a stand-in and its licence beside the files', () => {
    const faces: [string, string][] = [
      ['Inter', 'Inter Variable'], ['Geist', 'Geist Variable'], ['Manrope', 'Manrope Variable'], ['Archivo', 'Archivo Variable'],
      ['Onest', 'Onest Variable'], ['Host Grotesk', 'Host Grotesk Variable'], ['TikTok Sans', 'TikTok Sans Variable'],
      ['Atkinson Hyperlegible Next', 'Atkinson Hyperlegible Next Variable'], ['Special Gothic', 'Special Gothic Variable'],
      ['Mona Sans', 'Mona Sans Variable'], ['Familjen Grotesk', 'Familjen Grotesk Variable'],
      // The two whose tabular figures were fixed (scripts/build-fonts.py) load from src/assets/fonts under their own names.
      ['Schibsted Grotesk', 'Schibsted Grotesk Marquee'], ['Zalando Sans', 'Zalando Sans Marquee'],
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
    expect(resolveTypeface('comic-sans')).toBe('system')
    expect(resolveTypeface(undefined)).toBe('system')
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
  it('widen only the digits: tnum no longer swaps the full stop, the colon or the space', async () => {
    // The fixed files are woff2; their substitution tables can't be read here without a decoder, so this checks that
    // the page loads the fixed copies and not the published ones.
    for (const name of ['schibsted-grotesk', 'zalando-sans']) {
      expect(fontsCss).toContain(`../assets/fonts/${name}-latin-wght-normal.woff2`)
      expect(fontsCss).not.toContain(`@fontsource-variable/${name}/`)
      expect(existsSync(`${web}src/assets/fonts/${name}-latin-wght-normal.woff2`)).toBe(true)
    }
  })
})
