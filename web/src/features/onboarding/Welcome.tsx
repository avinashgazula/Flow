import { lazy, Suspense, useEffect, useRef, useState, type FormEvent } from 'react'
import { peekLink, takeLink } from '../../lib/hashLink'
import { libraryStore } from '../../lib/store/library'
import { settingsStore, useSettings } from '../../lib/store/settings'
import { Logo } from '../../components/Logo'
import { Icon } from '../../components/Icon'
import s from './Welcome.module.css'

/* Reading a setup file and joining a sync pull in the codec and the sync engine, so they load when asked for. */
const SetupImport = lazy(() => import('../settings/SetupImport').then((m) => ({ default: m.SetupImport })))
const WelcomeJoin = lazy(() => import('./WelcomeJoin').then((m) => ({ default: m.WelcomeJoin })))
const WelcomeLogIn = lazy(() => import('./WelcomeAccount').then((m) => ({ default: m.WelcomeLogIn })))
const WelcomeCreate = lazy(() => import('./WelcomeAccount').then((m) => ({ default: m.WelcomeCreate })))

const steps = {
  login: 'Log in to Marquee',
  create: 'Create an account',
  setup: 'Import a setup',
  join: 'Join Marquee Sync',
  key: 'Add your TMDB key',
}

const choices = [
  ['create', 'plus', 'Create an account'],
  ['setup', 'download', 'Import a setup'],
  ['key', 'library', 'Use a TMDB key'],
  ['join', 'link', 'Join Marquee Sync'],
] as const

export function Welcome() {
  const saved = useSettings((x) => x.tmdbKey)
  const [key, setKey] = useState(saved)
  const [state, setState] = useState<'idle' | 'checking' | 'error'>('idle')
  const [message, setMessage] = useState('')
  // A setup or sync link opened by address goes straight to its review, or to the join with the link filled in.
  const [arrived] = useState(() => {
    const link = peekLink()
    return link ? { other: link.kind === 'setup' ? ('setup' as const) : ('join' as const), link: link.link } : undefined
  })
  // Taken once it is on screen: in development the first render runs twice, and the second must still find it.
  useEffect(() => {
    takeLink('setup')
    takeLink('sync')
  }, [])
  const [other, setOther] = useState<keyof typeof steps | undefined>(arrived?.other)

  const previous = useRef(other)
  const heading = useRef<HTMLHeadingElement>(null)
  useEffect(() => {
    if (!other && previous.current) {
      document.getElementById(`welcome-${previous.current}`)?.focus()
    } else if (other && document.activeElement === document.body) {
      heading.current?.focus()
    }
    previous.current = other
  }, [other])

  const back = () => setOther(undefined)
  const addKey = () => setOther('key')

  async function submit(event: FormEvent) {
    event.preventDefault()
    const value = key.trim()
    if (!value || state === 'checking') return
    setState('checking')
    try {
      const bearer = value.length > 40
      const response = await fetch(`https://api.themoviedb.org/3/configuration${bearer ? '' : `?api_key=${encodeURIComponent(value)}`}`, {
        headers: bearer ? { Authorization: `Bearer ${value}` } : {},
      })
      if (!response.ok) throw new Error(response.status === 401 ? "TMDB didn’t accept that key. Check it and try again." : `TMDB answered ${response.status}. Try again in a moment.`)
      settingsStore.set({ tmdbKey: value, demo: false, onboarded: true })
    } catch (error) {
      setState('error')
      setMessage(error instanceof TypeError ? "Couldn’t reach TMDB. Check your connection and try again." : (error as Error).message)
    }
  }

  async function sample() {
    const { seedDemo } = await import('../../lib/tmdb/demo')
    if (libraryStore.get().watchlist.length === 0) seedDemo()
    settingsStore.set({ demo: true, onboarded: true })
  }

  return (
    <div className={s.welcome}>
      <header className={s.hero}>
        <span className={s.logo}>
          <Logo />
        </span>
        <h1 className={s.title} ref={heading} tabIndex={-1}>{other ? steps[other] : 'Open your library'}</h1>
        {!other && <p className={s.sub}>Log in to bring your watchlist, servers and saved progress to this browser.</p>}
      </header>
      <div className={s.setup}>
        {other === 'key' ? (
          <form className={s.form} onSubmit={submit}>
            <label className={s.label} htmlFor="tmdb-key">
              TMDB API Key
            </label>
            <input
              autoFocus
              id="tmdb-key"
              type="password"
              className="field"
              value={key}
              onChange={(e) => {
                setKey(e.target.value)
                setState('idle')
              }}
              placeholder="API key or read-access token"
              autoComplete="off"
              spellCheck={false}
              aria-invalid={state === 'error' || undefined}
              aria-describedby={state === 'error' ? 'tmdb-error tmdb-help' : 'tmdb-help'}
            />
            {state === 'error' && <p className={s.error} id="tmdb-error" role="alert">{message}</p>}
            <p className={s.hint} id="tmdb-help">
              For posters, cast and movie details,{' '}
              <a href="https://www.themoviedb.org/settings/api" target="_blank" rel="noreferrer">
                get a free key from TMDB
              </a>
              .
            </p>
            <div className={s.buttons}>
              <button className="btn btn-primary btn-large" type="submit" disabled={!key.trim() || state === 'checking'}>
                {state === 'checking' ? 'Checking…' : 'Continue'}
              </button>
              <button className="btn btn-quiet" type="button" onClick={back} disabled={state === 'checking'}>
                Back
              </button>
            </div>
          </form>
        ) : other ? (
          <Suspense fallback={<p role="status" className={s.hint}>Loading…</p>}>
            {other === 'setup' ? (
              <SetupImport backups link={arrived?.other === 'setup' ? arrived.link : undefined} onImported={addKey} onCancel={back} />
            ) : other === 'login' ? (
              <WelcomeLogIn onBack={back} onNeedsKey={addKey} />
            ) : other === 'create' ? (
              <WelcomeCreate onBack={back} onNeedsKey={addKey} />
            ) : (
              <WelcomeJoin onBack={back} link={arrived?.other === 'join' ? arrived.link : undefined} />
            )}
          </Suspense>
        ) : (
          <>
            <div className={s.actions}>
              <button id="welcome-login" className="btn btn-primary btn-large" onClick={() => setOther('login')}>Log In</button>
              <button className="btn btn-secondary btn-large" onClick={sample}>
                <Icon name="play" size={16} /> Explore with Sample Data
              </button>
            </div>
            <ul className="rows">
              {choices.map(([step, icon, title]) => (
                <li key={step}>
                  <button id={`welcome-${step}`} className={`row ${s.alt}`} onClick={() => setOther(step)}>
                    <Icon name={icon} size={19} />
                    <span>{title}</span>
                    <Icon name="chevronRight" size={16} className="row-chevron" />
                  </button>
                </li>
              ))}
            </ul>
          </>
        )}
      </div>
    </div>
  )
}
