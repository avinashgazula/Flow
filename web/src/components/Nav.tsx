import { Link, useRouterState } from '@tanstack/react-router'
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { useSettings } from '../lib/store/settings'
import { setTheme, useTheme } from '../lib/theme'
import { orderTabs } from '../lib/tabs'
import { Icon } from './Icon'
import { Logo } from './Logo'
import { GlassMaterial } from './GlassMaterial'
import s from './Nav.module.css'

// A spring with a little bounce, as a CSS easing: the pane overshoots its new tab by a hair and settles.
const spring = 'linear(0, 0.21 6%, 0.56 14%, 0.86 24%, 1.03 35%, 1.07 44%, 1.05 54%, 1.01 66%, 0.995 80%, 1)'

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
      { duration: 420, easing: spring },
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
  const [top, setTop] = useState(true)
  const [pointerTarget, setPointerTarget] = useState<string>()
  // Where the pane was when a tab was chosen by pointer, for the new one to move from.
  const was = useRef<DOMRect | undefined>(undefined)
  const header = useRef<HTMLElement>(null)
  const sample = useSettings((x) => x.demo)
  const saved = useSettings((x) => x.tabOrder)
  const tabs = orderTabs(saved)
  const dark = useTheme() === 'dark'

  useEffect(() => {
    let last = window.scrollY
    let queued = false
    const update = () => {
      queued = false
      const y = Math.max(0, window.scrollY)
      setTop(y < 8)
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
  const selection = (to: string) => current(to) && <Selection from={pointerTarget === to ? was.current : undefined} />
  const choose = (to: string) => (event: React.MouseEvent<HTMLAnchorElement>) => {
    const pointer = event.detail > 0
    was.current = pointer ? event.currentTarget.parentElement?.querySelector('[data-glass-selection]')?.getBoundingClientRect() : undefined
    setPointerTarget(pointer ? to : undefined)
  }

  return (
    <>
      {/* Keyboard focus anywhere in the bar brings it back, so a hidden bar never holds the focus. */}
      <header ref={header} className={s.top} data-away={away ? '' : undefined} data-top={top ? '' : undefined} onFocus={() => setAway(false)}>
        <Link to="/" className={s.brand} aria-label="Marquee home">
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
          <button type="button" className={`${s.cell} ${s.theme}`} aria-label={dark ? 'Light mode' : 'Dark mode'} onClick={() => setTheme(dark ? 'light' : 'dark')}>
            <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4" aria-hidden="true" focusable="false">
              <circle cx="12" cy="12" r="9" />
              <path d="M12 3a9 9 0 0 1 0 18z" fill="currentColor" />
            </svg>
          </button>
        </div>
      </header>
      <nav className={s.bottom} aria-label="Tabs">
        <GlassMaterial className={s.material} />
        {tabs.map((t) => (
          <Link key={t.to} to={t.to} viewTransition={false} className={s.bottomTab} aria-current={current(t.to) ? 'page' : undefined}
            onClick={choose(t.to)}>
            {selection(t.to)}
            <span className={s.bottomIcon}>
              <Icon name={t.icon} className={s.label} size={20} strokeWidth={2} filled={false} />
            </span>
            <span>{t.label}</span>
          </Link>
        ))}
      </nav>
    </>
  )
}
