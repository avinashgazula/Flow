import { lazy, Suspense, useEffect, useRef, useState, type FormEvent } from 'react'
import { peekLink, takeLink } from '../../lib/hashLink'
import { libraryStore } from '../../lib/store/library'
import { settingsStore, useSettings } from '../../lib/store/settings'
import { Logo } from '../../components/Logo'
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
  ['create', 'Create an account'],
  ['setup', 'Import a setup'],
  ['key', 'Use a TMDB key'],
  ['join', 'Join Marquee Sync'],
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
    settingsStore.set({ demo: true, onboarded: true })
    const { seedDemo } = await import('../../lib/tmdb/demo')
    if (libraryStore.get().watchlist.length === 0) seedDemo()
  }

  return (
    <div className={s.welcome}>
      <header className={s.hero}>
        <span className={s.logo}>
          <Logo />
        </span>
        <h1 className={s.title} ref={heading} tabIndex={-1}>{other ? steps[other] : 'Open your library'}</h1>
        {!other && <p className={s.sub}>Log in to pick up where you left off, or try Marquee with sample data. No account needed for the demo.</p>}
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
              readOnly={state === 'checking'}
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
                Explore with Sample Data
              </button>
            </div>
            <ul className="rows">
              {choices.map(([step, title]) => (
                <li key={step}>
                  <button id={`welcome-${step}`} className={`row ${s.alt}`} onClick={() => setOther(step)}>
                    <span>{title}</span>
                    <svg aria-hidden="true" width="16" height="16" viewBox="0 0 16 16" fill="none">
                      <path d="m6 3 5 5-5 5" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" />
                    </svg>
                  </button>
                </li>
              ))}
            </ul>
            <a className={s.download} href={`${import.meta.env.BASE_URL}about/#get`}>Get Marquee for Mac, Apple TV or iOS</a>
          </>
        )}
      </div>
    </div>
  )
}
