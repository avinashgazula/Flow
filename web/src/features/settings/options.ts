import type { DetailTextSize, PaletteChoice } from '../../lib/store/settings'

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

/** The colour themes Appearance offers, in the order shown (testdata/contracts/themes.json lists the same ids and titles). */
export const palettes: { value: PaletteChoice; label: string; detail: string }[] = [
  { value: 'blackLeather', label: 'Black Leather', detail: 'The default. Charcoal hide, a cream ticket and brass.' },
  { value: 'whiteLeather', label: 'White Leather', detail: 'Ivory hide with saddle brown, espresso in the dark.' },
  { value: 'blackMarble', label: 'Black Marble', detail: 'Cool black stone with a silver vein.' },
  { value: 'whiteMarble', label: 'White Marble', detail: 'White stone with a rose vein, graphite in the dark.' },
  { value: 'matinee', label: 'Matinee', detail: 'Warm black and white with tangerine.' },
  { value: 'sherbet', label: 'Sherbet', detail: 'Pink bouclé with violet, burgundy in the dark.' },
  { value: 'lavender', label: 'Lavender', detail: 'Lavender terrazzo with terracotta, plum in the dark.' },
  { value: 'pistachio', label: 'Pistachio', detail: 'Sage linen with cherry, forest green in the dark.' },
  { value: 'peach', label: 'Peach', detail: 'Mother-of-pearl with copper and teal, bronze in the dark.' },
  { value: 'driveIn', label: 'Drive-In', detail: 'Dusk blue with headlight yellow, or tail-light red by day.' },
]

/** The sizes Title Pages text can be set in, as the apps' Text Size. The page scales its own type steps to match
 *  (DetailScreen.module.css). */
export const textSizes: { value: DetailTextSize; label: string }[] = [
  { value: 'small', label: 'Small' },
  { value: 'standard', label: 'Default' },
  { value: 'large', label: 'Large' },
  { value: 'extraLarge', label: 'Extra Large' },
]
