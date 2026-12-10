import { Link, type LinkProps } from '@tanstack/react-router'
import { useMemo, type ReactNode, type Ref } from 'react'
import type { ImageKind } from '../lib/tmdb/images'
import { Artwork } from './Artwork'
import { Icon } from './Icon'
import { markZoomSource } from './zoom'
import { rank, toFacts, type CardStatus, type Fact, type PrintPart } from './printLayout'
import s from './Frame.module.css'

/* Frame: Marquee's one repeating object. A still or a poster in artwork's rounded shape, its title under it, and one
   quiet line of facts under the title ("S3 E7 · 18m left"). Progress is a thin red bar along the foot of the picture.

   - Plate: the rounded picture, with its progress bar and (unless hidden) its line of facts.
   - PrintLine: the line of facts alone.
   - FrameCard: a whole item for a list or grid: the plate, a title and its line, as one link. In a `cell` (Continue
     Watching) the card is a tinted cell whose words invert to blue; elsewhere a blue ring rounds the picture.

   A line always carries something real. No line without facts. */

export { rank, type PrintPart } from './printLayout'

/** The line of facts. It wraps when the room is short and clips its second row, so what is lost is the last fact and
 *  never half of one. The time left is marked in red. */
const statusIcons = { newEpisode: 'sparkles', upNext: 'skipForward', watched: 'check', episodes: 'stack', onServer: 'server' } as const
const statusOrder: CardStatus[] = ['newEpisode', 'upNext', 'watched', 'episodes', 'onServer']

export function PrintLine({ print = [], hidden, cinema }: { print?: PrintPart[]; hidden?: boolean; cinema?: boolean }) {
  const facts = useMemo(() => toFacts(print), [print])
  // No facts still takes the line, so every caption under a row of cards starts its title at the same height.
  if (facts.length === 0) return <span className={s.print} aria-hidden="true" />
  const statuses = cinema ? facts
    .filter((fact): fact is Fact & { status: CardStatus } => fact.status !== undefined)
    .sort((a, b) => statusOrder.indexOf(a.status) - statusOrder.indexOf(b.status)) : []
  if (statuses.length) {
    const context = facts.filter((fact) => !fact.status).map((fact) => fact.text).join(' · ')
    return (
      <span className={s.statusCaption} aria-hidden="true">
        <span className={s.statusRow}>
          {statuses.map((fact, i) => (
            <span key={fact.status} className={s.status} data-card-status={fact.status} title={fact.text}>
              <Icon name={statusIcons[fact.status]} size={13} />
              {i === 0 && <span>{fact.text}</span>}
            </span>
          ))}
        </span>
        {context && <span className={s.statusContext} title={context}>{context}</span>}
      </span>
    )
  }
  return (
    <span className={s.print} aria-hidden={hidden || undefined}>
      {facts.map((f, i) => (
        <span key={i} className={f.key ? s.key : undefined}>
          {f.text}
        </span>
      ))}
    </span>
  )
}

export interface PlateProps {
  /** A still is 16:9, a poster 2:3. The size comes from the parent: the plate fills its width. */
  shape: 'still' | 'poster'
  artPath?: string
  /** Which TMDB size ladder `artPath` comes from. Defaults to backdrop for stills, poster for posters. */
  artKind?: ImageKind
  /** CSS `sizes`: how wide the frame renders. */
  sizes: string
  /** The first screen's largest image: fetched at once, never lazily. */
  priority?: boolean
  /** 0 to 1: the red bar along the picture's foot. Leave out for a title not started; 0 draws the empty bar. */
  progress?: number
  print?: PrintPart[]
  /** Kept so an older caller still compiles; the printed line has one size. */
  stripSize?: 'lead' | 'title' | 'still' | 'poster'
  /** Shown in the frame when there's no artwork. */
  fallback?: string
  /** For a still whose own picture is missing (an episode with none): the artwork given is the show's, dimmed, and this
   *  large text ("E7") sits over it, so the frame is never an empty box. */
  stand?: string
  /** The printed line is read by the link's own label: leave it out of a screen reader's second pass. */
  hideStrip?: boolean
  className?: string
}

export function Plate({ shape, artPath, artKind, sizes, priority, progress, print, fallback, stand, hideStrip, className }: PlateProps) {
  return (
    <span className={`${s.plate} ${className ?? ''}`} data-shape={shape}>
      <span className={`${s.shot} art-shape`}>
        <Artwork zoom path={artPath} kind={artKind ?? (shape === 'still' ? 'backdrop' : 'poster')} alt="" sizes={sizes} priority={priority} className={s.frame} fallback={fallback} />
        {stand && <span className={s.stand} aria-hidden="true">{stand}</span>}
        {progress !== undefined && (
          <span className={s.bar} aria-hidden="true">
            <i style={{ width: `${Math.round(Math.max(0, Math.min(1, progress)) * 100)}%` }} />
          </span>
        )}
      </span>
      {!hideStrip && print && print.length > 0 && <PrintLine print={print} hidden />}
    </span>
  )
}

export interface FrameCardProps extends Omit<PlateProps, 'hideStrip' | 'className'> {
  /** Opens a page: the same props a router Link takes (`to`, `params`, `search`). */
  link?: LinkProps
  /** Or runs something. One of `link` and `onSelect` is needed. */
  onSelect?: () => void
  /** Left out when Show Titles Under Posters is off: the label still names the item. */
  title?: string
  /** Plain facts that close the line under the title (a year, a genre), after `print`. */
  meta?: string
  /** What a screen reader says: "Breaking Bad, season 3 episode 7, 18 minutes left, ends 9:30 PM". */
  label: string
  /** Pointer rests on it, or it takes keyboard focus: prefetch the page behind it. */
  onIntent?: () => void
  /** The row's <li>, for a caller that wants to know when it nears the screen. */
  itemRef?: Ref<HTMLLIElement>
  /** Can't be played here: dimmed, with the reason in `meta`. */
  dimmed?: boolean
  /** Not actionable yet (an episode that hasn't aired): a button that does nothing. Dims it too. */
  disabled?: boolean
  /** A cell (Continue Watching): picture and words share one tinted rounded card, and the words invert to blue. */
  cell?: boolean
  /** More lines under the meta (inline spans), like an episode's synopsis. */
  extra?: ReactNode
  /** Home can render status facts as compact tags, apart from the caption's metadata. */
  cinema?: boolean
  /** Sits in the item beside the link, for a control that can't live inside it (Remove). */
  children?: ReactNode
}

/** An item in a list or grid: a plate, its title and one line of facts; the whole of it one link (or button). Renders an
 *  <li>. Hover and focus put a blue ring round the picture (the words turn blue in a cell). */
export function FrameCard({ link, onSelect, title, meta, label, onIntent, itemRef, dimmed, disabled, cell, extra, children, print, cinema, ...plate }: FrameCardProps) {
  const inside = (
    <>
      <Plate {...plate} hideStrip />
      {/* The spoken label is the name: it starts with the title, and says the print and meta in full words. */}
      <span className="sr-only">{label}</span>
      {/* The title, then one quiet line under it, as the lead and the title page set their facts: where you are and how
          long is left for something started (the time left in red), otherwise only what is worth knowing about you
          (watched, a new episode, on your server). The caller's meta closes the same line. */}
      <span className={s.words} data-cinema={cinema ? '' : undefined} data-meta={cinema && meta ? '' : undefined} aria-hidden="true">
        {title && <span className={s.title}>{title}</span>}
        <PrintLine cinema={cinema} print={[...(print ?? []), ...(meta ? [{ text: meta, rank: rank.year + 1 }] : [])]} />
        {extra}
      </span>
    </>
  )
  const shared = {
    className: s.card,
    'data-dimmed': dimmed || disabled ? '' : undefined,
    'data-cell': cell ? '' : undefined,
    onPointerEnter: (e: { pointerType: string }) => e.pointerType === 'mouse' && onIntent?.(),
    onFocus: onIntent,
  }
  return (
    <li className={s.item} ref={itemRef} role="listitem">
      {link ? (
        <Link {...link} {...shared} onClick={markZoomSource} viewTransition>
          {inside}
        </Link>
      ) : (
        <button type="button" {...shared} onClick={onSelect} disabled={disabled}>
          {inside}
        </button>
      )}
      {children}
    </li>
  )
}
