import { Link, type LinkProps } from '@tanstack/react-router'
import type { ReactNode } from 'react'
import { Icon } from './Icon'
import s from './SectionHeader.module.css'

/** The one header every section wears (a shelf on Home, Explore, Library and Search, a title page's Cast, Seasons, Reviews):
 *  the section's name in Plex Sans semibold, in its own title case, and, where there is a page behind it, a chevron after
 *  it. The name itself is the link ("See All Trending Movies"), so there is no separate See All to find or to miss.
 *
 *  `id` goes on the name, for the section's `aria-labelledby`: the section is called by its name, not by the link's longer
 *  spoken label. `picker` stands in for the name where the name is a choice (a title page's Season N). `end` is for what sits at the far end (scroll buttons, a count, an action). */
export function SectionHeader({ id, title, picker, link, note, end, className }: { id?: string; title: string; picker?: ReactNode; link?: LinkProps; note?: ReactNode; end?: ReactNode; className?: string }) {
  return (
    <div className={`${s.head} ${className ?? ''}`}>
      <h2 className={s.heading}>
        {link ? (
          <Link {...link} className={s.link} aria-label={`See All ${title}`}>
            <span id={id} className={s.title}>
              {title}
            </span>
            <Icon name="chevronRight" size={18} strokeWidth={2.8} />
          </Link>
        ) : (
          <span id={id} className={s.title}>
            {picker ?? title}
          </span>
        )}
      </h2>
      {note && <span className={s.note}>{note}</span>}
      {end && <div className={s.end}>{end}</div>}
    </div>
  )
}
