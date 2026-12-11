import { useQuery } from '@tanstack/react-query'
import { Link } from '@tanstack/react-router'
import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore, type CSSProperties, type KeyboardEvent, type PointerEvent } from 'react'
import { Artwork } from '../../components/Artwork'
import { Icon } from '../../components/Icon'
import { nameSize } from '../detail/nameSize'
import { prefetchDetail, q } from '../../lib/queries'
import { library, mediaKey, useLibrary, type Progress } from '../../lib/store/library'
import type { MediaItem } from '../../lib/tmdb/types'
import { heroFacts, watchedFraction } from './logic'
import { swipeTurn, turnTo } from './leadTurn'
import { advancesByItself } from './shelfQuery'
import cinema from '../../styles/Cinema.module.css'
import s from './Lead.module.css'

/** A title the lead can show, and where the viewer left off when they have. */
export interface LeadItem {
  item: MediaItem
  progress?: Progress
}

/** The artwork fills the viewport width, or a tall cover crop on phones. */
export const leadSizes = '(max-width: 720px) max(100vw, 130svh), 100vw'

/** How long a pick stays up before the next one. */
const dwell = 8000
/** How long a swipe takes to finish, as --dur-move. */
const settleMs = 250

const noMotion = '(prefers-reduced-motion: reduce)'
function useReducedMotion() {
  return useSyncExternalStore(
    (on) => {
      const media = matchMedia(noMotion)
      media.addEventListener('change', on)
      return () => media.removeEventListener('change', on)
    },
    () => matchMedia(noMotion).matches,
    () => false,
  )
}

/** Home's featured title pairs a still with its title, facts, synopsis, and playback actions.
 *
 *  With several titles it turns through them (up to ten top picks; what is in progress is in Continue Watching, and a pick that was started still has its Resume). It turns by itself
 *  with a cross-fade (never while the pointer or keyboard focus is in it, while a finger is on it, off screen, with the tab
 *  hidden or under reduced motion). A swipe on a touch screen follows the finger; the arrow keys turn it from inside it;
 *  the pager's buttons select a title; the optional pause button stops rotation. Choosing a title is deciding where
 *  to stop, so it stays put from then on. */
export function Lead({ slides, auto }: { slides: LeadItem[]; auto: boolean }) {
  const [{ at, previous }, setSelection] = useState({ at: 0, previous: -1 })
  const [hold, setHold] = useState(false)
  const [stopped, setStopped] = useState(false)
  const [visible, setVisible] = useState(true)
  const [artworkReady, setArtworkReady] = useState(false)
  /** Which neighbour a swipe is showing (1 the next, -1 the previous), and whether the finger is down or letting go. */
  const [peek, setPeek] = useState<-1 | 0 | 1>(0)
  const [phase, setPhase] = useState<'idle' | 'drag' | 'settle'>('idle')
  /** Set for the frame in which a swipe hands over to the next slide, so nothing fades while it does. */
  const [instant, setInstant] = useState(false)
  const reduced = useReducedMotion()
  const root = useRef<HTMLElement>(null)
  const pager = useRef<HTMLDivElement>(null)
  const track = useRef<HTMLDivElement>(null)
  const drag = useRef<{ id: number; x: number; y: number; last: number; lastAt: number; velocity: number; locked: boolean } | null>(null)
  const settle = useRef<Animation | null>(null)
  const many = slides.length > 1
  const here = Math.min(at, slides.length - 1)
  const mayWarmNeighbors = artworkReady || !slides[here]?.item.backdrop
  const select = (index: number) => {
    setSelection((current) => index === current.at ? current : { at: index, previous: current.at })
  }

  const running = advancesByItself({ setting: auto, slides: slides.length, reducedMotion: reduced })
  const turning = running && !hold && !stopped && visible && phase === 'idle'
  useEffect(() => {
    if (!turning) return
    const timer = setInterval(() => {
      if (!document.hidden) {
        setSelection(({ at }) => ({ at: turnTo(at, 1, slides.length), previous: at }))
      }
    }, dwell)
    return () => clearInterval(timer)
  }, [turning, slides.length])

  // Off screen it holds still: scrolled past, there is no one to turn it for.
  useEffect(() => {
    const el = root.current
    if (!el || typeof IntersectionObserver === 'undefined') return
    const watch = new IntersectionObserver(([e]) => e && setVisible(e.isIntersecting), { threshold: 0.35 })
    watch.observe(el)
    return () => watch.disconnect()
  }, [])

  useEffect(() => () => settle.current?.cancel(), [])

  // Reset the track after React has made the incoming slide current, before the browser paints the handover.
  useLayoutEffect(() => {
    if (!instant || phase !== 'idle') return
    track.current?.style.removeProperty('transform')
    settle.current?.cancel()
    settle.current = null
  }, [instant, phase])

  useEffect(() => {
    if (!instant) return
    let frame = requestAnimationFrame(() => {
      frame = requestAnimationFrame(() => setInstant(false))
    })
    return () => cancelAnimationFrame(frame)
  }, [instant])

  const go = (to: number, immediate = false) => {
    if (phase !== 'idle') return
    if (immediate) setInstant(true)
    select(turnTo(to, 0, slides.length))
    // Choosing a title is deciding where to stop: it stays put from here on.
    setStopped(true)
  }

  const onKeyDown = (e: KeyboardEvent) => {
    if (!many || e.altKey || e.ctrlKey || e.metaKey) return
    const delta = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0
    if (!delta) return
    e.preventDefault()
    // The outgoing slide becomes inert. Keep arrow navigation inside the pager if it held focus.
    if (e.target instanceof Element && e.target.closest('[data-current]')) {
      pager.current?.querySelector('button')?.focus({ preventScroll: true })
    }
    go(turnTo(here, delta, slides.length), true)
  }

  // Move one track rather than changing an inherited style for the artwork, content and controls on every touch event.
  const translate = (dx: number) => `translateX(${dx}px)`
  const onDown = (e: PointerEvent<HTMLDivElement>) => {
    if (!many || e.pointerType === 'mouse' || !e.isPrimary || drag.current || phase !== 'idle') return
    drag.current = { id: e.pointerId, x: e.clientX, y: e.clientY, last: e.clientX, lastAt: e.timeStamp, velocity: 0, locked: false }
  }
  const onMove = (e: PointerEvent<HTMLDivElement>) => {
    const d = drag.current
    if (!d || d.id !== e.pointerId) return
    const dx = e.clientX - d.x
    if (!d.locked) {
      // The page scrolls up and down under the finger (touch-action: pan-y): only a mostly sideways move is ours.
      if (Math.abs(dx) < 8 || Math.abs(dx) < Math.abs(e.clientY - d.y)) return
      d.locked = true
      e.currentTarget.setPointerCapture(e.pointerId)
      setPhase('drag')
    }
    const dt = e.timeStamp - d.lastAt
    if (dt > 0) d.velocity = ((e.clientX - d.last) / dt) * 1000
    d.last = e.clientX
    d.lastAt = e.timeStamp
    if (!reduced) {
      e.currentTarget.style.transform = translate(dx)
      setPeek(dx < 0 ? 1 : dx > 0 ? -1 : 0)
    }
  }
  const onUp = (e: PointerEvent<HTMLDivElement>) => {
    const d = drag.current
    if (!d || d.id !== e.pointerId) return
    drag.current = null
    if (!d.locked) return
    const width = e.currentTarget.getBoundingClientRect().width
    const turn = swipeTurn(e.clientX - d.x, d.velocity, width)
    const done = () => {
      if (turn !== 0) {
        setStopped(true)
        select(turnTo(here, turn, slides.length))
      }
      // Nothing fades on the frame the neighbour takes over from the slide it was sliding in beside.
      setInstant(true)
      setPhase('idle')
      setPeek(0)
    }
    if (reduced) return done()
    // The slides finish the move the finger started, to the next one or back, then hand over.
    const element = e.currentTarget
    const animation = element.animate(
      [{ transform: element.style.transform }, { transform: translate(-turn * width) }],
      { duration: settleMs, easing: getComputedStyle(element).getPropertyValue('--ease-out').trim(), fill: 'forwards' },
    )
    settle.current = animation
    setPhase('settle')
    void animation.finished.then(done, () => {})
  }
  const onCancel = (e: PointerEvent<HTMLDivElement>) => {
    // Touch starts with capture on the pressed child. Ignore that child's loss when the track takes over.
    if (e.type === 'lostpointercapture' && e.target !== e.currentTarget) return
    const d = drag.current
    if (!d || d.id !== e.pointerId) return
    drag.current = null
    if (!d.locked) return
    setInstant(true)
    setPhase('idle')
    setPeek(0)
  }

  return (
    <section
      ref={root}
      className={s.lead}
      data-theme="dark"
      data-cinema-hero=""
      data-phase={phase}
      data-instant={instant ? '' : undefined}
      aria-roledescription={many ? 'carousel' : undefined}
      aria-label="Featured titles"
      onPointerEnter={() => setHold(true)}
      onPointerLeave={() => setHold(false)}
      onFocus={() => setHold(true)}
      onBlur={(e) => !e.currentTarget.contains(e.relatedTarget) && setHold(false)}
      onKeyDown={onKeyDown}
    >
      <div ref={track} className={s.track} onPointerDown={onDown} onPointerMove={onMove} onPointerUp={onUp} onPointerCancel={onCancel} onLostPointerCapture={onCancel}>
        {slides.map((slide, i) => {
          const gap = Math.min(Math.abs(i - here), slides.length - Math.abs(i - here))
          const role = i === here ? 'current' : peek !== 0 && i === turnTo(here, peek, slides.length) ? 'peek' : undefined
          // Keep the outgoing artwork mounted through the cross-fade, even when jumping several picks.
          if (role === undefined && i !== previous && !(mayWarmNeighbors && gap <= 1)) return null
          return <Slide key={mediaKey(slide.item.type, slide.item.id)} lead={slide} role={role}
            first={i === 0} peek={peek}
            onArtworkSettled={role === 'current' && !artworkReady ? () => setArtworkReady(true) : undefined} />
        })}
      </div>
      {many && <Pager ref={pager} count={slides.length} at={here} onGo={go} running={running} stopped={stopped} onToggle={() => setStopped((v) => !v)} announce={!turning} />}
    </section>
  )
}

/** One title: its artwork, facts and actions. All of it moves together
 *  when swiped. Only the slide on show (or the neighbour a swipe is bringing in) is visible, read or reached. */
function Slide({ lead, role, first, peek, onArtworkSettled }: { lead: LeadItem; role?: 'current' | 'peek'; first: boolean; peek: -1 | 0 | 1; onArtworkSettled?: () => void }) {
  const { item, progress } = lead
  const current = role === 'current'
  // The lists a lead is picked from don't carry a certification.
  const detail = useQuery({ ...q.detail(item.type, item.id), enabled: current })
  const inWatchlist = useLibrary((l) => l.watchlist.some((e) => e.key === mediaKey(item.type, item.id)))
  const facts = heroFacts(item, progress, detail.data?.certification)
  const season = progress?.episode ? { season: progress.episode.season } : undefined
  const Heading = current ? 'h2' : 'p'
  const style = { '--side': role === 'peek' ? peek : 0 } as CSSProperties

  return (
    <div className={s.slide} data-current={current ? '' : undefined} data-peek={role === 'peek' ? '' : undefined} style={style} aria-hidden={current ? undefined : true} inert={!current}>
      <div className={cinema.art} aria-hidden="true">
        <Artwork path={item.backdrop} kind="backdrop" alt="" sizes={leadSizes} priority={first} className={cinema.fill} onSettled={onArtworkSettled} />
      </div>
      <div className={cinema.fade} aria-hidden="true" />
      <div className={s.words}>
        <Heading className={cinema.name} data-size={nameSize(item.title)}>{item.title}</Heading>
        {facts.length > 0 && (
          <p className={s.facts}>
            {facts.map((f, i) => (
              <span key={i}>{f}</span>
            ))}
          </p>
        )}
        {item.overview && <p className={s.summary}>{item.overview}</p>}
        {progress && (
          <span className={s.progress} aria-hidden="true">
            <i style={{ width: `${Math.round(watchedFraction(progress) * 100)}%` }} />
          </span>
        )}
        <div className={s.actions}>
          {progress ? (
            <Link to="/watch/$type/$id" params={{ type: item.type, id: item.id }} search={progress.episode ? { season: progress.episode.season, episode: progress.episode.episode } : {}} className={`btn btn-primary btn-large ${s.play}`} onPointerEnter={() => prefetchDetail(item)}>
              <Icon name="play" size={18} /> Resume
            </Link>
          ) : (
            <Link to="/title/$type/$id" params={{ type: item.type, id: item.id }} search={{ play: true }} className={`btn btn-primary btn-large ${s.play}`} onPointerEnter={() => prefetchDetail(item)}>
              <Icon name="play" size={18} /> Play
            </Link>
          )}
          <button type="button" className={`btn btn-secondary btn-circle ${s.add}`} onClick={() => library.toggleWatchlist(item)} aria-pressed={inWatchlist} aria-label={inWatchlist ? 'Remove from Watchlist' : 'Add to Watchlist'} title={inWatchlist ? 'Remove from Watchlist' : 'Add to Watchlist'}>
            <Icon name={inWatchlist ? 'check' : 'plus'} size={24} strokeWidth={2.4} />
          </button>
          <Link to="/title/$type/$id" params={{ type: item.type, id: item.id }} search={season} className={s.info} onPointerEnter={() => prefetchDetail(item)} aria-label={`More Info about ${item.title}`}>
            More Info <Icon name="chevronRight" size={16} />
          </Link>
        </div>
      </div>
    </div>
  )
}

/** The visible counter and live announcement share the same selection. */
function Pager({ ref, count, at, onGo, running, stopped, onToggle, announce }: { ref: React.Ref<HTMLDivElement>; count: number; at: number; onGo: (i: number, immediate: boolean) => void; running: boolean; stopped: boolean; onToggle: () => void; announce: boolean }) {
  return (
    <div ref={ref} className={s.pager} role="group" aria-label="Choose a title">
      <button type="button" className="btn btn-secondary btn-circle" aria-label="Previous featured title"
        onClick={(event) => onGo(turnTo(at, -1, count), event.detail === 0)}>
        <Icon name="chevronLeft" />
      </button>
      <span className={s.count} aria-hidden="true">{String(at + 1).padStart(2, '0')} / {String(count).padStart(2, '0')}</span>
      <button type="button" className="btn btn-secondary btn-circle" aria-label="Next featured title"
        onClick={(event) => onGo(turnTo(at, 1, count), event.detail === 0)}>
        <Icon name="chevronRight" />
      </button>
      {running && (
        <button type="button" className="btn btn-quiet btn-circle" onClick={onToggle} aria-label={stopped ? 'Turn automatic rotation back on' : 'Stop automatic rotation'}>
          <Icon name={stopped ? 'play' : 'pause'} size={14} />
        </button>
      )}
      <span className="sr-only" role="status" aria-live={announce ? 'polite' : 'off'}>
        {`Title ${at + 1} of ${count}`}
      </span>
    </div>
  )
}

/** The lead's place while nothing is known yet: the still from the last visit if there is one (the page's HTML painted it
 *  already), else a flat block. Either way the box is the final size, so nothing moves. */
export function LeadGhost() {
  const still = lastLead()
  return (
    <div className={s.lead} data-theme="dark" data-cinema-hero="" aria-hidden="true">
      <div className={s.track}>
        <div className={s.slide} data-current="">
          <span className={cinema.art}>{still && <img className={s.ghostImg} src={still.d.split(' ')[0]} srcSet={still.d} sizes={leadSizes} alt="" fetchPriority="high" />}</span>
          <div className={cinema.fade} />
        </div>
      </div>
    </div>
  )
}

/** The lead's still is remembered for the next visit: index.html preloads it and paints it before any script
 *  runs (`flow.lcp`: the address list, its sizes, and the page it belongs to). */
export function lastLead(): { d: string } | null {
  try {
    const h = JSON.parse(localStorage.getItem('flow.lcp') ?? 'null')
    return h && h.path === location.pathname && typeof h.d === 'string' ? { d: h.d } : null
  } catch {
    return null
  }
}
