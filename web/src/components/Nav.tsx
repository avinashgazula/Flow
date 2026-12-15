import { Link, useNavigate, useRouterState } from '@tanstack/react-router'
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { useSettings } from '../lib/store/settings'
import { orderTabs } from '../lib/tabs'
import { Icon } from './Icon'
import { Logo } from './Logo'
import { GlassMaterial } from './GlassMaterial'
import s from './Nav.module.css'

// A spring with a little bounce, as a CSS easing: the pane overshoots its new tab by a hair and settles.
const settle = {
  duration: 280,
  easing: 'linear(0, 0.21 6%, 0.56 14%, 0.86 24%, 1.03 35%, 1.07 44%, 1.05 54%, 1.01 66%, 0.995 80%, 1)',
}

/** The glass pane under the current tab. Chosen by pointer, it flows over from the tab it was under, swelling a little
 *  on the way, like a drop of the glass moving across; with reduced motion, or chosen any other way, it is just there. */
function Selection({ from }: { from?: DOMRect }) {
  const ref = useRef<HTMLSpanElement>(null)
  useLayoutEffect(() => {
    const pane = ref.current
    if (!pane || !from || !pane.animate || matchMedia('(prefers-reduced-motion: reduce)').matches) return
    const to = pane.getBoundingClientRect()
    if (!to.width || !to.height) return
    const dx = from.left + from.width / 2 - (to.left + to.width / 2)
    const dy = from.top + from.height / 2 - (to.top + to.height / 2)
    pane.animate(
      [{ transform: `translate(${dx}px, ${dy}px) scale(${(from.width / to.width) * 1.14}, ${(from.height / to.height) * 1.1})` }, { transform: 'none' }],
      settle,
    )
    // Only on the first paint in its new place; it never animates again where it is.
  }, [])
  return <span ref={ref} aria-hidden="true" data-glass-selection="" className={s.selection} />
}

/** Floating navigation above the artwork, with a thumb-reachable dock on phones. */
export function Nav() {
  const path = useRouterState({ select: (r) => r.location.pathname })
  // The live player is full screen too, and is reached by ?play= on the Live TV page.
  const liveFull = useRouterState({ select: (r) => r.location.pathname === '/live' && typeof (r.location.search as Record<string, unknown>).play === 'string' })
  const [away, setAway] = useState(false)
  const [atTop, setAtTop] = useState(true)
  const [pointerTarget, setPointerTarget] = useState<string>()
  // Where the pane was when a tab was chosen by pointer, for the new one to move from.
  const was = useRef<DOMRect | undefined>(undefined)
  const header = useRef<HTMLElement>(null)
  const dock = useRef<HTMLElement>(null)
  const navigate = useNavigate()
  // The tab the dock keeps showing when it shrinks on a page that isn't one of the tabs (a title, a person).
  const lastTab = useRef('/')
  // A drag of the dock's pane across the tabs (see onDockDown), and the tab it is over.
  const drag = useRef<{ id: number; x0: number; y0: number; pane: HTMLElement; centre: number; moved: boolean; over?: string; barLeft: number; barRight: number; tabLeft: number; half: number; slots: { to?: string; left: number; right: number }[] } | null>(null)
  const [over, setOver] = useState<string>()
  const swallowClick = useRef(false)
  const sample = useSettings((x) => x.demo)
  const saved = useSettings((x) => x.tabOrder)
  const tabs = orderTabs(saved)
  // The pane moves independently. Only the newly resolved screen fades, so the
  // dock stays interactive and neither keyboard navigation nor first paint waits.
  const resolvedPath = useRouterState({ select: (r) => r.resolvedLocation?.pathname })
  const previous = useRef(resolvedPath)
  useLayoutEffect(() => {
    const from = previous.current
    previous.current = resolvedPath
    if (!from || from === resolvedPath || resolvedPath !== pointerTarget || matchMedia('(prefers-reduced-motion: reduce)').matches) return
    const main = document.getElementById('main')
    if (!main?.animate) return
    const arrival = main.animate([{ opacity: 0.64 }, { opacity: 1 }], {
      duration: 150,
      easing: getComputedStyle(main).getPropertyValue('--ease-out').trim() || 'ease-out',
    })
    return () => arrival.cancel()
  }, [resolvedPath, pointerTarget])

  useEffect(() => {
    let last = window.scrollY
    let queued = false
    const update = () => {
      queued = false
      const y = Math.max(0, window.scrollY)
      setAtTop(y < 48)
      const delta = y - last
      // A twitch isn't a direction: wait for a few pixels before the bar moves either way.
      if (Math.abs(delta) < 6) return
      setAway(delta > 0 && y > (header.current?.offsetHeight ?? 0))
      last = y
    }
    const onScroll = () => {
      if (!queued) {
        queued = true
        requestAnimationFrame(update)
      }
    }
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => window.removeEventListener('scroll', onScroll)
  }, [])

  if (path.startsWith('/watch') || liveFull) return null
  const current = (to: string) => (to === '/' ? path === '/' : path.startsWith(to))
  const here = tabs.find((t) => current(t.to))?.to
  if (here) lastTab.current = here
  // As iOS's tab bar does, the dock shrinks to the tab you are on while you scroll down the page, and grows back when
  // you scroll up or tap it.
  const compact = away && !over
  const shown = here ?? lastTab.current
  const selection = (to: string) => current(to) && <Selection from={pointerTarget === to ? was.current : undefined} />
  const choose = (to: string) => (event: React.MouseEvent<HTMLAnchorElement>) => {
    if (swallowClick.current) {
      // The press was a drag of the pane, which has already chosen.
      swallowClick.current = false
      event.preventDefault()
      return
    }
    if (compact && event.currentTarget.closest('nav') === dock.current) {
      event.preventDefault()
      setAway(false)
      return
    }
    const pointer = event.detail > 0
    was.current = pointer ? event.currentTarget.parentElement?.querySelector('[data-glass-selection]')?.getBoundingClientRect() : undefined
    setPointerTarget(pointer ? to : undefined)
  }

  /* The pane under the current tab can be dragged along the dock like a lens, as on iOS: it follows the finger, swells a
     little, and letting go over another tab goes there, with the pane settling into it. A press that doesn't move is
     an ordinary tap. */
  const onDockDown = (event: React.PointerEvent<HTMLElement>) => {
    if (compact || !event.isPrimary || event.button !== 0 || !dock.current) return
    const tab = (event.target as Element).closest<HTMLElement>('[aria-current="page"][data-tab]')
    const pane = tab?.querySelector<HTMLElement>('[data-glass-selection]')
    if (!tab || !pane) return
    const box = pane.getBoundingClientRect()
    const bar = dock.current.getBoundingClientRect()
    const tabBox = tab.getBoundingClientRect()
    const slots = [...dock.current.querySelectorAll<HTMLElement>('[data-tab]')].map((el) => {
      const r = el.getBoundingClientRect()
      return { to: el.dataset.tab, left: r.left, right: r.right }
    })
    drag.current = { id: event.pointerId, x0: event.clientX, y0: event.clientY, pane, centre: box.left + box.width / 2, moved: false, barLeft: bar.left, barRight: bar.right, tabLeft: tabBox.left, half: tabBox.width / 2, slots }
  }
  const onDockMove = (event: React.PointerEvent<HTMLElement>) => {
    const d = drag.current
    if (!d || d.id !== event.pointerId || !dock.current) return
    const dx = event.clientX - d.x0
    if (!d.moved) {
      if (Math.abs(dx) < 8 || Math.abs(dx) <= Math.abs(event.clientY - d.y0)) return
      for (const animation of d.pane.getAnimations()) animation.cancel()
      d.moved = true
      dock.current.setPointerCapture(event.pointerId)
      dock.current.setAttribute('data-dragging', '')
    }
    const centre = Math.min(Math.max(d.centre + dx, d.barLeft + d.half), d.barRight - d.half)
    const still = matchMedia('(prefers-reduced-motion: reduce)').matches
    d.pane.style.transform = `translateX(${centre - (d.tabLeft + d.half)}px)${still ? '' : ' scale(1.12, 1.08)'}`
    const to = d.slots.find((s) => centre >= s.left && centre <= s.right)?.to
    if (to !== d.over) {
      d.over = to
      setOver(to)
    }
  }
  const onDockUp = (event: React.PointerEvent<HTMLElement>) => {
    if (event.type === 'lostpointercapture' && event.target !== event.currentTarget) return
    const d = drag.current
    if (!d || d.id !== event.pointerId) return
    drag.current = null
    if (!d.moved) return
    swallowClick.current = true
    // The click that follows a drag lands on the dock itself (it holds the pointer); clear the guard after it.
    setTimeout(() => (swallowClick.current = false), 0)
    dock.current?.removeAttribute('data-dragging')
    setOver(undefined)
    const to = event.type === 'pointerup' ? d.over : undefined
    const landed = d.pane.getBoundingClientRect()
    const moved = d.pane.style.transform
    d.pane.style.transform = ''
    if (to && to !== here) {
      was.current = landed
      setPointerTarget(to)
      void navigate({ to, viewTransition: false })
    } else if (d.pane.animate && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
      d.pane.animate([{ transform: moved }, { transform: 'none' }], settle)
    }
  }

  return (
    <>
      {/* Keyboard focus anywhere in the bar brings it back, so a hidden bar never holds the focus. */}
      <header ref={header} className={s.top} data-at-top={atTop ? '' : undefined} data-away={away ? '' : undefined} onFocus={() => setAway(false)}>
        <Link to="/" className={`${s.brand} ${s.capsule}`} aria-label="Marquee home">
          <GlassMaterial className={s.material} />
          <Logo />
        </Link>
        <nav className={`${s.links} ${s.capsule}`} aria-label="Main">
          <GlassMaterial className={s.material} />
          {tabs.map((t) => (
            <Link key={t.to} to={t.to} viewTransition={false} className={`${s.cell} ${s.link}`} aria-current={current(t.to) ? 'page' : undefined}
              onClick={choose(t.to)}>
              {selection(t.to)}
              <span className={s.label}>{t.label}</span>
            </Link>
          ))}
        </nav>
        <div className={`${s.end} ${s.capsule}`}>
          <GlassMaterial className={s.material} />
          {/* The catalogue, the credits and the streams on every screen are made up while this is on: say so,
              plainly, and link to where it is turned off. It is not there otherwise. */}
          {sample && (
            <Link to="/settings" className={`${s.cell} ${s.sample}`} aria-label="Sample data is on. Open Settings to turn it off.">
              <span>Sample<span className={s.wide}> data</span></span>
            </Link>
          )}
          <Link to="/settings" className={`${s.cell} ${s.settings}`} aria-label="Settings" aria-current={current('/settings') ? 'page' : undefined}>
            <Icon name="settings" size={20} strokeWidth={2} />
          </Link>
        </div>
      </header>
      <nav ref={dock} className={s.bottom} aria-label="Tabs" data-compact={compact ? '' : undefined}
        onFocus={(event) => { if (event.target.matches(':focus-visible')) setAway(false) }}
        onPointerDown={onDockDown} onPointerMove={onDockMove} onPointerUp={onDockUp} onPointerCancel={onDockUp}
        onLostPointerCapture={onDockUp}>
        <GlassMaterial className={s.material} />
        {tabs.map((t) => (
          <Link key={t.to} to={t.to} viewTransition={false} className={s.bottomTab} aria-current={current(t.to) ? 'page' : undefined}
            data-tab={t.to} data-shown={shown === t.to ? '' : undefined} data-over={over === t.to ? '' : undefined}
            // A link is draggable by default, and the browser's drag of it would cancel the drag of the pane.
            draggable={false}
            aria-label={compact && shown === t.to ? `${t.label}. Show all tabs` : undefined}
            onClick={choose(t.to)}>
            {selection(t.to)}
            <span className={s.bottomIcon}>
              <Icon name={t.icon} className={s.label} size={20} strokeWidth={2} filled={false} />
            </span>
            <span className={s.bottomLabel}>{t.label}</span>
          </Link>
        ))}
      </nav>
    </>
  )
}
