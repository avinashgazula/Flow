import type { LinkProps } from '@tanstack/react-router'
import { useId, useRef, type ReactNode } from 'react'
import '../features/home/installCardMenu'
import { onGridKeyDown, onRowKeyDown, RowArrows, useRowArrows } from './listNav'
import { rank } from './printLayout'
import { prefetchDetail } from '../lib/queries'
import { posterOf } from '../lib/ratings/posters'
import type { MediaItem } from '../lib/tmdb/types'
import { spokenPick } from '../features/home/logic'
import { LazyCardMenu } from '../features/home/LazyCardMenu'
import { FrameCard } from './Frame'
import { SectionHeader } from './SectionHeader'
import s from './PosterRow.module.css'

/** Posters of other titles, each with its name and year. */
function Posters({ items, current }: { items: MediaItem[]; current?: { type: string; id: number } }) {
  return items.map((m) =>
    // The title the viewer is on (a collection's own film) is a poster that says so, and goes nowhere.
    current && m.type === current.type && m.id === current.id ? (
      <FrameCard
        key={`${m.type}${m.id}`}
        shape="poster"
        artPath={posterOf(m)}
        sizes="(max-width: 720px) 30vw, 150px"
        print={[{ text: 'Current', rank: rank.left }]}
        fallback={m.title}
        title={m.title}
        meta={m.year ? String(m.year) : undefined}
        label={`${spokenPick(m)}, the title you are on`}
        onSelect={() => window.scrollTo({ top: 0, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' })}
      />
    ) : (
    <FrameCard
      key={`${m.type}${m.id}`}
      shape="poster"
      artPath={posterOf(m)}
      sizes="(max-width: 720px) 30vw, 150px"
      fallback={m.title}
      title={m.title}
      meta={m.year ? String(m.year) : undefined}
      label={spokenPick(m)}
      link={{ to: '/title/$type/$id', params: { type: m.type, id: m.id } }}
      onIntent={() => prefetchDetail(m)}
    >
      <LazyCardMenu item={m} />
    </FrameCard>
    ),
  )
}

/** One row of posters at one size, like Home's: a scrolling row on phones, then five across and seven
 *  from 1100px (the rest are the phone's scroll). Renders nothing for an empty list. */
export function PosterRow({ title, items, current, action, link }: { title: string; items: MediaItem[]; now?: number; current?: { type: string; id: number }; action?: ReactNode; link?: LinkProps }) {
  const id = useId()
  const row = useRef<HTMLUListElement>(null)
  const arrows = useRowArrows(row)
  if (items.length === 0) return null
  return (
    <section className={s.section} data-row-section="" aria-labelledby={id}>
      <SectionHeader
        id={id}
        title={title}
        link={link}
        end={
          <>
            {action}
            <RowArrows title={title} canBack={arrows.canBack} canForward={arrows.canForward} onScroll={arrows.scroll} />
          </>
        }
      />
      <ul className={s.row} ref={row} onKeyDown={onRowKeyDown}>
        <Posters items={items.slice(0, 12)} current={current} />
      </ul>
    </section>
  )
}

/** Every poster, wrapping at one size; off-screen ones skip layout and paint until near. */
export function PosterWall({ items, label }: { items: MediaItem[]; now?: number; label: string }) {
  return (
    <ul className={s.wall} aria-label={label} onKeyDown={(e) => onGridKeyDown(e)}>
      <Posters items={items} />
    </ul>
  )
}
