// Reading Berkeley Mono's licensed files into @font-face rules. The build plugin that ships them is
// scripts/licensedFonts.ts; this part is pure, so it is tested here.

/** The licensed face the site serves when its files are present (scripts/licensedFonts.ts). */
export const family = 'Berkeley Mono'

export interface LicensedFace {
  file: string
  weight: string
  style: 'normal' | 'italic'
}

/** Reads a face's weight and style from its file name: BerkeleyMono-Bold.woff2, BerkeleyMono-BoldOblique.woff2,
 *  BerkeleyMonoVariable-Italic.woff2 and the like. A variable file covers every weight. */
export function faceFor(file: string): LicensedFace | undefined {
  if (!/\.woff2$/i.test(file)) return undefined
  const name = file.replace(/\.woff2$/i, '').toLowerCase()
  const style = /italic|oblique/.test(name) ? 'italic' : 'normal'
  const weights: [RegExp, string][] = [
    [/variable|\bvf\b|-vf/, '100 900'],
    [/thin|hairline/, '100'],
    [/extra-?light|ultra-?light/, '200'],
    [/light/, '300'],
    [/medium/, '500'],
    [/semi-?bold|demi-?bold/, '600'],
    [/extra-?bold|ultra-?bold/, '800'],
    [/black|heavy/, '900'],
    [/bold/, '700'],
  ]
  const weight = weights.find(([pattern]) => pattern.test(name))?.[1] ?? '400'
  return { file, weight, style }
}

/** The @font-face rules for the faces found, each pointing at its built address. */
export function faceRules(faces: (LicensedFace & { href: string })[]): string {
  return faces
    .map((f) => `@font-face{font-family:"${family}";font-style:${f.style};font-weight:${f.weight};font-display:swap;src:local("${family}"),url("${f.href}") format("woff2")}`)
    .join('')
}
