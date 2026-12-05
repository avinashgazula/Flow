import { Link, useRouterState } from '@tanstack/react-router'
import { lazy, Suspense, useEffect, useRef, useState } from 'react'
import { useSettings } from '../lib/store/settings'
import { setTheme, useTheme } from '../lib/theme'
import { orderTabs } from '../lib/tabs'
import { Icon } from './Icon'
import { Logo } from './Logo'
import bevelMap from '../assets/glass-bevel.png'
import s from './Nav.module.css'

const GlassSelection = lazy(() => import('./GlassSelection'))

/** Floating navigation above the artwork, with a thumb-reachable dock on phones. */
export function Nav() {
  const path = useRouterState({ select: (r) => r.location.pathname })
  // The live player is full screen too, and is reached by ?play= on the Live TV page.
  const liveFull = useRouterState({ select: (r) => r.location.pathname === '/live' && typeof (r.location.search as Record<string, unknown>).play === 'string' })
  const [away, setAway] = useState(false)
  const [top, setTop] = useState(true)
  const [pointerTarget, setPointerTarget] = useState<string>()
  const [motionReady, setMotionReady] = useState(false)
  const header = useRef<HTMLElement>(null)
  const sample = useSettings((x) => x.demo)
  const saved = useSettings((x) => x.tabOrder)
  const tabs = orderTabs(saved)
  const dark = useTheme() === 'dark'

  useEffect(() => {
    // The current tab has a CSS pill from the first paint. Fetch Motion after the page can be used.
    if (window.requestIdleCallback) {
      const id = window.requestIdleCallback(() => setMotionReady(true), { timeout: 1200 })
      return () => window.cancelIdleCallback(id)
    }
    const id = window.setTimeout(() => setMotionReady(true), 400)
    return () => window.clearTimeout(id)
  }, [])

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
  const selection = (to: string, dock: 'top' | 'bottom') => current(to) && (
    motionReady ? (
      <Suspense fallback={<span aria-hidden="true" className={s.selection} />}>
        <GlassSelection dock={dock} animate={pointerTarget === to} />
      </Suspense>
    ) : <span aria-hidden="true" className={s.selection} />
  )

  return (
    <>
      <svg className={s.filter} width="0" height="0" aria-hidden="true" focusable="false">
        <defs>
          <filter id="marquee-glass-bevel" x="0%" y="0%" width="100%" height="100%" colorInterpolationFilters="sRGB">
            <feImage href={bevelMap} x="0%" y="0%" width="100%" height="100%" preserveAspectRatio="none" result="bevel" />
            <feDisplacementMap in="SourceGraphic" in2="bevel" scale="22" xChannelSelector="R" yChannelSelector="G" />
          </filter>
        </defs>
      </svg>
      {/* Keyboard focus anywhere in the bar brings it back, so a hidden bar never holds the focus. */}
      <header ref={header} className={s.top} data-away={away ? '' : undefined} data-top={top ? '' : undefined} onFocus={() => setAway(false)}>
        <Link to="/" className={s.brand} aria-label="Marquee home">
          <Logo />
        </Link>
        <nav className={`${s.links} ${s.capsule}`} aria-label="Main">
          <span className={`${s.material} liquid-glass`} aria-hidden="true" />
          {tabs.map((t) => (
            <Link key={t.to} to={t.to} viewTransition={false} className={`${s.cell} ${s.link}`} aria-current={current(t.to) ? 'page' : undefined}
              onClick={(event) => setPointerTarget(event.detail > 0 ? t.to : undefined)}>
              {selection(t.to, 'top')}
              <span className={s.label}>{t.label}</span>
            </Link>
          ))}
        </nav>
        <div className={`${s.end} ${s.capsule}`}>
          <span className={`${s.material} liquid-glass`} aria-hidden="true" />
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
        <span className={`${s.material} liquid-glass`} aria-hidden="true" />
        {tabs.map((t) => (
          <Link key={t.to} to={t.to} viewTransition={false} className={s.bottomTab} aria-current={current(t.to) ? 'page' : undefined}
            onClick={(event) => setPointerTarget(event.detail > 0 ? t.to : undefined)}>
            <span className={s.bottomIcon}>
              {selection(t.to, 'bottom')}
              <Icon name={t.icon} className={s.label} size={20} strokeWidth={2} filled={false} />
            </span>
            <span>{t.label}</span>
          </Link>
        ))}
      </nav>
    </>
  )
}
