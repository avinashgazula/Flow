import { useQuery } from '@tanstack/react-query'
import { useState } from 'react'
import { Artwork } from '../../components/Artwork'
import { q } from '../../lib/queries'
import { imageURL, srcSet } from '../../lib/tmdb/images'
import { imageTone, type Tone } from '../../lib/tmdb/logoTone'
import type { MediaDetail } from '../../lib/tmdb/types'
import { heroFactsLine } from './logic'
import { nameSize } from './nameSize'
import s from './TitleHero.module.css'

/** The backdrop is cropped to the upper part of the frame on phones and to the right on desktop. */
const heroSizes = '(max-width: 720px) max(100vw, 500px), 78vw'

/** Artwork, a fixed title slot, and the title's facts occupy the frame. */
export function TitleHero({ detail: d, genres, children }: { detail: MediaDetail; genres: string[]; children?: React.ReactNode }) {
  const logo = useQuery(q.logo(d.type, d.id))
  const [broken, setBroken] = useState(false)
  // Known once the logo has loaded: until then it isn't shown, so it never flashes in the wrong colour.
  const [tone, setTone] = useState<Tone>()
  const path = logo.data && !broken ? logo.data : undefined
  // Until the logo question is answered the slot is empty (and the name is spoken), so a title never flashes its name and then swaps.
  const settled = !logo.isPending
  const line = heroFactsLine(d, genres)

  return (
    <header className={s.hero} data-theme="dark">
      <div className={s.art} style={{ viewTransitionName: 'title-art' }}>
        <Artwork path={d.backdrop} kind="backdrop" alt="" sizes={heroSizes} priority className={s.fill} />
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
