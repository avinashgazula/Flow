import type { MediaDetail } from '../../lib/tmdb/types'

/* What the screen between Play and the film does with a long wait: the film's own pictures follow each other, its logo
   lights up from one end to the other, and after a while there is something to read. The apps' rules, from FlowKit's
   `OpeningWait`. */

/** How much of the logo is lit, of 1, after `seconds`. What has really loaded counts when it is further; between those steps
 *  it goes on by itself, ever more slowly. It is never all lit before the film is there. */
export function openingLit(loaded: number, seconds: number): number {
  if (loaded >= 1) return 1
  return Math.min(0.96, Math.max(loaded, 0.92 * (1 - Math.exp(-Math.max(0, seconds) / 7)), 0.04))
}

/** How long a picture has the screen before the next one fades in over it, in seconds. */
export const eachPicture = 3

/** The pictures that follow the title's own artwork, and that artwork again at the end, so they can go round. */
export function openingPictures(detail: Pick<MediaDetail, 'stills' | 'backdrop'> | undefined, artwork: string | undefined): string[] {
  const others = (detail?.stills ?? []).filter((path) => path !== artwork)
  const own = artwork ?? detail?.backdrop
  return others.length ? [...others, ...(own ? [own] : [])] : []
}

/** Which of `count` facts is on show after `seconds`: none at first, as most films are there by then, and the last one stays. */
export function openingFact(seconds: number, count: number): number | undefined {
  if (count < 1 || seconds < 4) return undefined
  return Math.min(count - 1, Math.floor((seconds - 4) / 5))
}

/** Something to read about the title: its tagline, who is in it and who made it. Nothing of what happens in it. */
export function openingFacts(detail: Pick<MediaDetail, 'tagline' | 'cast' | 'crew'> | undefined): string[] {
  if (!detail) return []
  const facts: string[] = []
  const tagline = detail.tagline?.trim()
  if (tagline) facts.push(tagline)
  const cast = (detail.cast ?? []).map((c) => c.name).filter(Boolean).slice(0, 3)
  if (cast.length) facts.push(`With ${named(cast)}`)
  for (const [role, words] of [['Creator', 'Created by'], ['Director', 'Directed by']]) {
    const people = [...new Set((detail.crew ?? []).filter((c) => c.role === role && c.name).map((c) => c.name))].slice(0, 2)
    if (!people.length) continue
    facts.push(`${words} ${named(people)}`)
    break
  }
  return facts
}

function named(names: string[]): string {
  return names.length > 1 ? `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}` : names[0]!
}
