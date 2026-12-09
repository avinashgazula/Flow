import { useQuery } from '@tanstack/react-query'
import { useEffect, useState } from 'react'
import { Artwork } from '../../components/Artwork'
import { q } from '../../lib/queries'
import { imageURL, srcSet } from '../../lib/tmdb/images'
import { imageTone, type Tone } from '../../lib/tmdb/logoTone'
import type { MediaDetail } from '../../lib/tmdb/types'
import { heroFactsLine } from './logic'
import { nameSize } from './nameSize'
import s from './TitleHero.module.css'

/** How wide the backdrop renders, for `srcset`: the window, except on a phone where it is cropped to a tall box. */
const heroSizes = '(max-width: 720px) 100vh, 100vw'

/** The top of a title page, as Home's lead is: the backdrop runs edge to edge and up under the top bar, fading into the page, and
 *  over the fade sit the title's logo (its name in the display face when TMDB has none) and one line of facts with the
 *  certification as an outlined badge. The logo slot and the facts line are their final height from the first paint, so
 *  nothing moves when the logo, or the rest of the details, arrive; the logo fades in.
 *
 *  It sets `data-hero` on <html> while it is on the page, which turns the top bar transparent over it (Nav.module.css). */
export function TitleHero({ detail: d, genres, children }: { detail: MediaDetail; genres: string[]; children?: React.ReactNode }) {
  const logo = useQuery(q.logo(d.type, d.id))
  const [broken, setBroken] = useState(false)
  // Known once the logo has loaded: until then it isn't shown, so it never flashes in the wrong colour.
  const [tone, setTone] = useState<Tone>()
  const path = logo.data && !broken ? logo.data : undefined
  // Until the logo question is answered the slot is empty (and the name is spoken), so a title never flashes its name and then swaps.
  const settled = !logo.isPending
  const line = heroFactsLine(d, genres)

  useEffect(() => {
    document.documentElement.setAttribute('data-hero', '')
    return () => document.documentElement.removeAttribute('data-hero')
  }, [])

  return (
    <header className={s.hero} data-theme="dark">
      <div className={s.art} style={{ viewTransitionName: 'title-art' }}>
        <Artwork path={d.backdrop} kind="backdrop" alt="" sizes={heroSizes} priority fallback={d.title} className={s.fill} />
      </div>
      <div className={s.fade} aria-hidden="true" />
      <div className={s.words}>
        <div className={s.slot}>
          <h1 className={s.name} data-size={path ? undefined : nameSize(d.title)} data-ready={settled ? '' : undefined}>
            {path ? (
              <img className={s.logo} data-tone={tone} src={imageURL(path, 500)} srcSet={srcSet(path, 'logo')} sizes="(max-width: 720px) 72vw, 40vw" alt={d.title} crossOrigin="anonymous" decoding="async" onLoad={(e) => setTone(imageTone(e.currentTarget))} onError={() => setBroken(true)} />
            ) : settled ? (
              d.title
            ) : (
              <span className="sr-only">{d.title}</span>
            )}
          </h1>
        </div>
        <p className={s.facts}>
          {line.parts.map((part, i) => (
            <span key={part} className={s.part}>
              {i > 0 && <span className="sr-only">, </span>}
              {part}
            </span>
          ))}
          {line.certification && (
            <span className={s.badge}>
              <span className="sr-only">{line.parts.length ? ', rated ' : 'Rated '}</span>
              {line.certification}
            </span>
          )}
        </p>
        {children}
      </div>
    </header>
  )
}

/** The page under the hero while nothing is known: the same box, so the page doesn't move when the details land. */
export function HeroGhost() {
  return (
    <header className={s.hero} data-theme="dark" aria-hidden="true">
      <div className={s.art} />
      <div className={s.fade} />
    </header>
  )
}
