import { Link, useRouterState } from '@tanstack/react-router'
import { useEffect, useRef, useState } from 'react'
import { useSettings } from '../lib/store/settings'
import { setTheme, useTheme } from '../lib/theme'
import { orderTabs } from '../lib/tabs'
import { Icon } from './Icon'
import { Logo } from './Logo'
import s from './Nav.module.css'

/** The top bar, quiet: the Marquee ticket, then the sections as sentence-case links (the current one a tinted pill), a small
 *  "Sample data" pill while sample data is on, and Settings and the Light/Dark toggle as round tinted icon buttons. It slides
 *  away while the page scrolls down and comes back as soon as it scrolls up. On phones the top bar keeps only the logo, the
 *  pill and the two buttons, and the sections move to a tab bar at the bottom (an icon over a label, the current tab with a
 *  tinted pill behind its icon), where a thumb reaches them. */
export function Nav() {
  const path = useRouterState({ select: (r) => r.location.pathname })
  // The live player is full screen too, and is reached by ?play= on the Live TV page.
  const liveFull = useRouterState({ select: (r) => r.location.pathname === '/live' && typeof (r.location.search as Record<string, unknown>).play === 'string' })
  const [away, setAway] = useState(false)
  // At the very top of the page. Over Home's lead the bar is then transparent (Nav.module.css); anywhere else it is paper.
  const [top, setTop] = useState(true)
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

  return (
    <>
      {/* Keyboard focus anywhere in the bar brings it back, so a hidden bar never holds the focus. */}
      <header ref={header} className={s.top} data-away={away ? '' : undefined} data-top={top ? '' : undefined} onFocus={() => setAway(false)}>
        <Link to="/" className={s.brand} aria-label="Marquee home">
          <Logo />
        </Link>
        <nav className={s.links} aria-label="Main">
          {tabs.map((t) => (
            <Link key={t.to} to={t.to} className={`${s.cell} ${s.link}`} aria-current={current(t.to) ? 'page' : undefined}>
              {t.label}
            </Link>
          ))}
        </nav>
        <div className={s.end}>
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
        {tabs.map((t) => (
          <Link key={t.to} to={t.to} className={s.bottomTab} aria-current={current(t.to) ? 'page' : undefined}>
            <span className={s.bottomIcon}>
              <Icon name={t.icon} size={20} strokeWidth={2} filled={false} />
            </span>
            <span>{t.label}</span>
          </Link>
        ))}
      </nav>
    </>
  )
}
