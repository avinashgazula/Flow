import type { FontChoice, TitleFontChoice } from './store/settings'

/* The website is set in Bricolage Grotesque (styles/fonts.css), with Ioskeley Mono for codes, and offers no choice.
   "inter" is only the value that settings, backups and sync keep for "the default", which the apps read too. */
export const typefaceIds: readonly FontChoice[] = ['inter']

/** Legacy saved font values all normalize to the default. */
export function resolveTypeface(_saved: unknown): FontChoice {
  return 'inter'
}

/** Legacy saved title font values all normalize to matching the body typeface. */
export function resolveTitleFace(_saved: unknown): TitleFontChoice {
  return 'text'
}

/** No-op: the typeface is applied directly via :root in styles/tokens.css. */
export function watchTypeface() {}
