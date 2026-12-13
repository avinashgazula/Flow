import type { LinkProps } from '@tanstack/react-router'
import type { ReactNode } from 'react'
import { SectionHeader } from '../../components/SectionHeader'
import { usePageTitle } from '../../lib/pageTitle'
import s from './PageHead.module.css'

/* The page head, the toolbar row and the ruled section the browsing screens share (Explore, Search, Library, Live TV).
   They are here and not in global.css because the title sits in a row with its count and a button. */

/** The page's title (the h1) with a small muted count after it. `compact` is a smaller title for a screen that must also fit a guide (Live TV). `back` is a link
 *  above the title (a list's way back to Library); `children` sit at the right too (a button beside the title). */
export function PageHead({ title, note, back, long, compact, children, as: Heading = 'h1' }: { title: string; note?: ReactNode; back?: ReactNode; long?: boolean; compact?: boolean; children?: ReactNode; as?: 'h1' | 'h2' }) {
  usePageTitle(Heading === 'h1' ? title : undefined)
  return (
    <header className={s.head}>
      {back && <div className={s.back}>{back}</div>}
      <div className={s.row}>
        <div className={s.titles}>
          <Heading className={s.title} data-long={long || undefined} data-compact={compact || undefined}>
            {title}
          </Heading>
          {note && <p className={s.note}>{note}</p>}
        </div>
        {children && <div className={s.aside}>{children}</div>}
      </div>
    </header>
  )
}

/** A row of filters and sorts under the head: capsules and pills with a gap between. */
export function Toolbar({ children, className = '', label }: { children: ReactNode; className?: string; label?: string }) {
  return (
    <div className={`${s.toolbar} ${className}`} role={label ? 'group' : undefined} aria-label={label}>
      {children}
    </div>
  )
}

/** A section of a page: the shared header (its name, a chevron and the link when there is a page behind it, a count at the
 *  far end), then the content. Sections are told apart by space and their titles, not by rules. */
export function Section({ id, title, count, link, end, children, className = '' }: { id: string; title: string; count?: number | string; link?: LinkProps; end?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <section className={`${s.section} ${className}`} aria-labelledby={id}>
      <SectionHeader id={id} title={title} link={link} end={count !== undefined || end ? <>{count !== undefined && <span className={`${s.sectionCount} num`}>{count}</span>}{end}</> : undefined} />
      {children}
    </section>
  )
}
