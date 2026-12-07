import type { DetailTextSize, FontChoice, PaletteChoice } from '../../lib/store/settings'

/* The choices the pickers offer. TMDB takes any ISO language-region pair; these are the common ones,
   and a saved value that isn't listed is added so it never silently changes. */

export const languages: { value: string; label: string }[] = [
  ['en-US', 'English (US)'], ['en-GB', 'English (UK)'], ['es-ES', 'Spanish (Spain)'], ['es-MX', 'Spanish (Mexico)'], ['fr-FR', 'French'],
  ['de-DE', 'German'], ['it-IT', 'Italian'], ['pt-BR', 'Portuguese (BR)'], ['pt-PT', 'Portuguese (PT)'], ['nl-NL', 'Dutch'],
  ['sv-SE', 'Swedish'], ['da-DK', 'Danish'], ['nb-NO', 'Norwegian'], ['fi-FI', 'Finnish'], ['pl-PL', 'Polish'], ['cs-CZ', 'Czech'],
  ['tr-TR', 'Turkish'], ['ru-RU', 'Russian'], ['uk-UA', 'Ukrainian'], ['el-GR', 'Greek'], ['he-IL', 'Hebrew'], ['ar-SA', 'Arabic'],
  ['hi-IN', 'Hindi'], ['ta-IN', 'Tamil'], ['te-IN', 'Telugu'], ['th-TH', 'Thai'], ['id-ID', 'Indonesian'], ['vi-VN', 'Vietnamese'],
  ['ja-JP', 'Japanese'], ['ko-KR', 'Korean'], ['zh-CN', 'Chinese (Simplified)'], ['zh-TW', 'Chinese (Traditional)'],
].map(([value, label]) => ({ value: value!, label: label! }))

export const regions: { value: string; label: string }[] = [
  ['US', 'United States'], ['GB', 'United Kingdom'], ['CA', 'Canada'], ['AU', 'Australia'], ['NZ', 'New Zealand'], ['IE', 'Ireland'],
  ['DE', 'Germany'], ['FR', 'France'], ['ES', 'Spain'], ['IT', 'Italy'], ['NL', 'Netherlands'], ['BE', 'Belgium'], ['CH', 'Switzerland'],
  ['AT', 'Austria'], ['SE', 'Sweden'], ['NO', 'Norway'], ['DK', 'Denmark'], ['FI', 'Finland'], ['PL', 'Poland'], ['PT', 'Portugal'],
  ['BR', 'Brazil'], ['MX', 'Mexico'], ['AR', 'Argentina'], ['IN', 'India'], ['JP', 'Japan'], ['KR', 'South Korea'], ['SG', 'Singapore'],
  ['ZA', 'South Africa'], ['AE', 'UAE'], ['TR', 'Türkiye'],
].map(([value, label]) => ({ value: value!, label: label! }))

/** Subtitle languages as two-letter codes, which is what the subtitle tracks and add-ons carry. */
export const subtitleChoices: { value: string; label: string }[] = [
  ['en', 'English'], ['es', 'Spanish'], ['fr', 'French'], ['de', 'German'], ['it', 'Italian'], ['pt', 'Portuguese'], ['nl', 'Dutch'],
  ['sv', 'Swedish'], ['da', 'Danish'], ['no', 'Norwegian'], ['fi', 'Finnish'], ['pl', 'Polish'], ['cs', 'Czech'], ['tr', 'Turkish'],
  ['ru', 'Russian'], ['el', 'Greek'], ['he', 'Hebrew'], ['ar', 'Arabic'], ['hi', 'Hindi'], ['th', 'Thai'], ['id', 'Indonesian'],
  ['vi', 'Vietnamese'], ['ja', 'Japanese'], ['ko', 'Korean'], ['zh', 'Chinese'],
].map(([value, label]) => ({ value: value!, label: label! }))

/** Audio languages: the title's own first, then the same languages as subtitles. */
export const audioChoices: { value: string; label: string }[] = [{ value: 'original', label: 'Original Language' }, ...subtitleChoices]

/** The list with the current value present, so an unusual saved choice still shows. */
export function withCurrent(list: { value: string; label: string }[], current: string) {
  return list.some((o) => o.value === current) ? list : [{ value: current, label: current }, ...list]
}

/** The typefaces Appearance offers, in the order shown. The sample text is set in each one. */
export const typefaces: { value: FontChoice; label: string; detail: string }[] = [
  { value: 'system', label: 'Default', detail: 'Instrument Sans, crisp and slightly narrow.' },
  { value: 'inter', label: 'Inter', detail: 'Clean and neutral, made for screens.' },
  { value: 'geist', label: 'Geist', detail: 'Precise and modern.' },
  { value: 'manrope', label: 'Manrope', detail: 'Rounded and friendly.' },
  { value: 'archivo', label: 'Archivo', detail: 'Sturdy and engineered, Studio’s natural partner.' },
  { value: 'onest', label: 'Onest', detail: 'Calm and open, with Cyrillic and Vietnamese.' },
  { value: 'hostGrotesk', label: 'Host Grotesk', detail: 'Close to Default, a little warmer.' },
  { value: 'tiktokSans', label: 'TikTok Sans', detail: 'Complete: Cyrillic, Greek and Vietnamese.' },
  { value: 'atkinson', label: 'Atkinson Hyperlegible', detail: 'Made so I, l and 1 can’t be confused.' },
  { value: 'specialGothic', label: 'Special Gothic', detail: 'Narrow, like a cinema’s lettering. Best for titles.' },
  { value: 'monaSans', label: 'Mona Sans', detail: 'Confident and a little mechanical.' },
  { value: 'familjen', label: 'Familjen Grotesk', detail: 'Scandinavian, with a single-storey a.' },
  { value: 'schibsted', label: 'Schibsted Grotesk', detail: 'Plain authority, like a newspaper.' },
  { value: 'zalando', label: 'Zalando Sans', detail: 'Clean, made for prices and busy grids.' },
  { value: 'mono', label: 'Mono', detail: 'A monospaced face for everything, small print included.' },
]

/** The colour themes Appearance offers, in the order shown, as the apps' Theme (testdata/contracts/themes.json lists the same
 *  ids and titles). `detail` says what marks and what acts, since the swatches can't. */
export const palettes: { value: PaletteChoice; label: string; detail: string }[] = [
  { value: 'admitOne', label: 'Admit One', detail: 'Marks and acts in one red, the ticket’s, on warm paper.' },
  { value: 'index', label: 'Index', detail: 'Marks in red and acts in blue, on white paper.' },
  { value: 'openingNight', label: 'Opening Night', detail: 'Marks in red and acts in bulb gold.' },
  { value: 'studio', label: 'Studio', detail: 'Acts in ink and marks in blue, with rounder corners, hairline rules and frosted glass.' },
]

/** The sizes Title Pages text can be set in, as the apps' Text Size. The page scales its own type steps to match
 *  (DetailScreen.module.css). */
export const textSizes: { value: DetailTextSize; label: string }[] = [
  { value: 'small', label: 'Small' },
  { value: 'standard', label: 'Default' },
  { value: 'large', label: 'Large' },
  { value: 'extraLarge', label: 'Extra Large' },
]
