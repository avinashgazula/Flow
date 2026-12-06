import { describe, expect, it } from 'vitest'
import { faceFor, faceRules } from './licensedFaces'

describe('licensed faces', () => {
  it('reads the weight and style from the file name', () => {
    expect(faceFor('BerkeleyMono-Regular.woff2')).toEqual({ file: 'BerkeleyMono-Regular.woff2', weight: '400', style: 'normal' })
    expect(faceFor('BerkeleyMono-Bold.woff2')?.weight).toBe('700')
    expect(faceFor('BerkeleyMono-SemiBold.woff2')?.weight).toBe('600')
    expect(faceFor('BerkeleyMono-ExtraBold.woff2')?.weight).toBe('800')
    expect(faceFor('BerkeleyMono-BoldOblique.woff2')).toMatchObject({ weight: '700', style: 'italic' })
    expect(faceFor('BerkeleyMono-Italic.woff2')).toMatchObject({ weight: '400', style: 'italic' })
    expect(faceFor('BerkeleyMonoVariable-Regular.woff2')?.weight).toBe('100 900')
  })

  it('ignores anything that is not a woff2', () => {
    expect(faceFor('BerkeleyMono-Regular.otf')).toBeUndefined()
    expect(faceFor('LICENSE.txt')).toBeUndefined()
  })

  it('writes a rule per face that prefers an installed copy', () => {
    const css = faceRules([{ file: 'a.woff2', weight: '400', style: 'normal', href: '/assets/a-1.woff2' }, { file: 'b.woff2', weight: '700', style: 'italic', href: '/assets/b-2.woff2' }])
    expect(css.match(/@font-face/g)).toHaveLength(2)
    expect(css).toContain('font-family:"Berkeley Mono";font-style:normal;font-weight:400')
    expect(css).toContain('src:local("Berkeley Mono"),url("/assets/b-2.woff2") format("woff2")')
    expect(faceRules([])).toBe('')
  })
})
