import { useQuery } from '@tanstack/react-query'
import { useEffect, useRef, useState } from 'react'
import { onRowKeyDown, RowArrows, useRowArrows } from '../../components/listNav'
import { SectionHeader } from '../../components/SectionHeader'
import { q } from '../../lib/queries'
import { spoilerParts } from '../../lib/reviewText'
import type { MediaType, Review } from '../../lib/tmdb/types'
import { userLocale } from '../../lib/time'
import s from './Reviews.module.css'

/** What viewers on TMDB and Trakt wrote, newest first, as one row of cards of one size: equal width and height, the words
 *  clamped, so a long review and a short one sit side by side evenly. A long one has Read More, which opens the whole
 *  review. Kept in its own chunk, and only asked for when the page is scrolled near it (DetailScreen), so a title page that is
 *  never scrolled that far costs nothing. A title nobody has reviewed has no section at all. */
export default function Reviews({ type, id, imdb }: { type: MediaType; id: number; imdb?: string }) {
  const { data } = useQuery(q.reviews(type, id, imdb))
  const [open, setOpen] = useState<Review>()
  const row = useRef<HTMLUListElement>(null)
  const arrows = useRowArrows(row)
  if (!data?.length) return null
  const sources = [...new Set(data.map((r) => (r.source === 'tmdb' ? 'TMDB' : 'Trakt')))].sort().join(' & ')
  return (
    <section className={s.reviews} data-row-section="" aria-labelledby="reviews-title">
      <SectionHeader id="reviews-title" title="Reviews" note={`From ${sources}`} end={<RowArrows title="Reviews" canBack={arrows.canBack} canForward={arrows.canForward} onScroll={arrows.scroll} />} />
      <ul className={s.list} ref={row} onKeyDown={onRowKeyDown}>
        {data.slice(0, 20).map((r) => (
          <li key={r.id}>
            <ReviewCard review={r} onOpen={() => setOpen(r)} />
          </li>
        ))}
      </ul>
      {open && <ReviewDialog review={open} onClose={() => setOpen(undefined)} />}
    </section>
  )
}

/** Past this many characters a review is longer than its card. */
const foldAt = 180

function byline(r: Review) {
  const date = r.date ? new Date(r.date).toLocaleDateString(userLocale, { day: 'numeric', month: 'short', year: 'numeric' }) : undefined
  return (
    <>
      {r.source === 'tmdb' ? 'TMDB' : 'Trakt'}
      {date && <> · <time dateTime={new Date(r.date!).toISOString().slice(0, 10)}>{date}</time></>}
    </>
  )
}

function Score({ review: r }: { review: Review }) {
  return r.rating !== undefined ? (
    <span className={s.score} aria-label={`Rated ${r.rating} out of 10`}>
      {r.rating}
      <span aria-hidden="true">/10</span>
    </span>
  ) : null
}

function ReviewCard({ review: r, onOpen }: { review: Review; onOpen: () => void }) {
  const [revealed, setRevealed] = useState(false)
  const long = r.text.length > foldAt || r.text.split('\n').length > 3
  const hidden = r.spoiler && !revealed
  const parts = spoilerParts(r.text)
  return (
    <article className={s.card} aria-label={`Review by ${r.author}`}>
      <header className={s.by}>
        <span className={s.who}>
          <span className={s.author}>{r.author}</span>
          <span className={s.meta}>{byline(r)}</span>
        </span>
        <Score review={r} />
      </header>
      <div className={s.body}>
        <p className={s.text} data-hidden={hidden ? '' : undefined} aria-hidden={hidden || undefined}>
          {parts.map((part, i) => (part.spoiler ? <Hidden key={i} text={part.text} all={revealed} /> : <span key={i}>{part.text}</span>))}
        </p>
        {hidden && (
          <button type="button" className={s.reveal} onClick={() => setRevealed(true)}>
            Show Spoilers
          </button>
        )}
      </div>
      <footer className={s.foot}>
        {r.spoiler && <span className={s.flag}>Spoilers</span>}
        {long && !hidden && (
          <button type="button" className={s.fold} onClick={onOpen} aria-haspopup="dialog">
            Read More
          </button>
        )}
      </footer>
    </article>
  )
}

/** One whole review, in a dialog (the browser's own modal, so focus stays inside it and Escape closes it). */
function ReviewDialog({ review: r, onClose }: { review: Review; onClose: () => void }) {
  const dialog = useRef<HTMLDialogElement>(null)
  const [revealed, setRevealed] = useState(false)
  useEffect(() => {
    const el = dialog.current
    if (el && !el.open) el.showModal()
  }, [])
  const parts = spoilerParts(r.text)
  const tagged = r.spoiler || parts.some((part) => part.spoiler)
  return (
    <dialog ref={dialog} className={s.dialog} aria-label={`Review by ${r.author}`} onClose={onClose} onClick={(e) => e.target === dialog.current && dialog.current?.close()}>
      <header className={s.by}>
        <span className={s.who}>
          <span className={s.author}>{r.author}</span>
          <span className={s.meta}>{byline(r)}</span>
        </span>
        <Score review={r} />
      </header>
      <p className={`${s.text} ${s.full}`} data-hidden={r.spoiler && !revealed ? '' : undefined}>
        {parts.map((part, i) => (part.spoiler ? <Hidden key={i} text={part.text} all={revealed || !!r.spoiler} /> : <span key={i}>{part.text}</span>))}
      </p>
      <div className={s.dialogFoot}>
        {tagged && (
          <button type="button" className={s.fold} onClick={() => setRevealed(!revealed)} aria-pressed={revealed}>
            {revealed ? 'Hide Spoilers' : 'Show Spoilers'}
          </button>
        )}
        <button type="button" className="btn btn-secondary" onClick={() => dialog.current?.close()}>
          Close
        </button>
      </div>
    </dialog>
  )
}

/** Words between spoiler tags: blurred until asked for (all of them with the review's Show Spoilers, or this one by a
 *  tap), and kept from a screen reader until then too. */
function Hidden({ text, all }: { text: string; all: boolean }) {
  const [shown, setShown] = useState(false)
  if (shown || all) return <span className={s.revealed}>{text}</span>
  return (
    <button type="button" className={s.hidden} onClick={() => setShown(true)} aria-label="Spoiler. Show it.">
      {/* The blurred words are drawn by CSS from the attribute, not set as text: the button's name is "Spoiler. Show it."
          on purpose, and an automated label check reads words in the DOM as the visible label it doesn't match. */}
      <span aria-hidden="true" data-text={text} />
    </button>
  )
}
