import { settingsStore, type FontChoice, type TitleFontChoice } from './store/settings'

/* The typefaces of text and of titles, as attributes on <html> that styles/tokens.css turns into --font and --font-title.
   index.html sets them before first paint from the saved settings (keep the ids there in step); this keeps them
   current when Settings changes them, here or in another tab. Inter is the default; 'system' remains the saved id for
   Instrument Sans so older preferences keep their meaning. */

export const typefaceIds: readonly FontChoice[] = [
  'inter', 'system', 'geist', 'manrope',
  'archivo', 'onest', 'hostGrotesk', 'tiktokSans', 'atkinson', 'specialGothic', 'monaSans', 'familjen', 'schibsted', 'zalando',
  'mono',
]

/** A saved value as a face we have: an older build's 'ioskeley' (Ioskeley Mono) is Mono now, and anything a newer
 *  build saved that this one doesn't know reads as Inter, the default. */
export function resolveTypeface(saved: unknown): FontChoice {
  if (saved === 'ioskeley') return 'mono'
  return typefaceIds.find((id) => id === saved) ?? 'inter'
}

/** A saved titles choice: one of the faces, or the text's (which is also what nothing, or an unknown face, reads as). */
export function resolveTitleFace(saved: unknown): TitleFontChoice {
  if (saved === 'ioskeley') return 'mono'
  return typefaceIds.find((id) => id === saved) ?? 'text'
}

const apply = () => {
  const settings = settingsStore.get()
  const root = document.documentElement
  root.dataset.font = resolveTypeface(settings.font)
  const title = resolveTitleFace(settings.titleFont)
  if (title === 'text') delete root.dataset.titleFont
  else root.dataset.titleFont = title
}

/** Follow the settings for the life of the page. Called once, at start. */
export function watchTypeface() {
  apply()
  settingsStore.subscribe(apply)
}
