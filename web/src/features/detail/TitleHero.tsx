import type { ReactNode } from 'react'
import { Artwork } from '../../components/Artwork'
import { usePageTitle } from '../../lib/pageTitle'
import type { MediaDetail } from '../../lib/tmdb/types'
import cinema from '../../styles/Cinema.module.css'
import { heroFactsLine } from './logic'
import { nameSize } from './nameSize'
import s from './TitleHero.module.css'

const heroSizes = '(max-width: 720px) max(100vw, 130svh), 100vw'

/** A full-width backdrop, a readable title, and the title's facts and actions. */
export function TitleHero({ detail, genres, children }: { detail: MediaDetail; genres: string[]; children?: ReactNode }) {
  usePageTitle(detail.title)
  const line = heroFactsLine(detail, genres)
  return (
    <header className={s.hero} data-theme="dark" data-cinema-hero>
      <div className={cinema.art} style={{ viewTransitionName: 'title-art' }}>
        <Artwork path={detail.backdrop} kind="backdrop" alt="" sizes={heroSizes} priority className={cinema.fill} />
      </div>
      <div className={cinema.fade} aria-hidden="true" />
      <div className={s.words}>
        <h1 className={cinema.name} data-size={nameSize(detail.title)}>{detail.title}</h1>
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

/** Holds the same height as the loaded artwork so the page below stays in place. */
export function HeroGhost() {
  return (
    <header className={s.hero} data-theme="dark" data-cinema-hero aria-hidden="true">
      <div className={cinema.art} />
      <div className={cinema.fade} />
    </header>
  )
}
