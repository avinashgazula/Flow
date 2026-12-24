import { useEffect, useRef, useState } from 'react'
import { Artwork } from '../../components/Artwork'
import { PlayerIcon } from './playerIcons'
import { imageURL } from '../../lib/tmdb/images'
import { keepFocus } from './keepFocus'
import { clock } from './format'
import { eachPicture, openingFact, openingLit } from './openingWait'
import s from './Player.module.css'

const slowAfter = 15_000
/** A little longer than the fade (--dur-move). */
const goneBy = 400
/** How often the light and the words move on, in seconds. The light's own transition is as long, so its steps join up. */
const step = 0.5

/** The pictures to lay over the title's own artwork: the one on show and the one it is fading in over. One follows another
 *  every few seconds, round and round, and none before it has loaded. */
function usePictures(paths: string[], running: boolean) {
  const [shown, setShown] = useState<{ number: number; path: string }[]>([])
  const all = paths.join('|')
  useEffect(() => {
    if (!running || !all) return
    const wanted = all.split('|')
    const ready: string[] = []
    let settled = false
    let stopped = false
    let number = 0
    let since = 0
    // One at a time: the film needs the connection more.
    void (async () => {
      for (const path of wanted) {
        const image = new Image()
        const loaded = await new Promise<boolean>((done) => {
          image.onload = () => done(true)
          image.onerror = () => done(false)
          image.src = imageURL(path, 1280)!
        })
        // Ready to draw, so the fade doesn't start with a hitch. One that can't say so is shown all the same.
        if (loaded) await image.decode().catch(() => undefined)
        if (stopped) return
        if (loaded) ready.push(path)
      }
      settled = true
    })()
    const timer = setInterval(() => {
      since += step
      // Round again only when there is more than one, and not before they have all come.
      if (since < eachPicture || !(number < ready.length || (settled && ready.length > 1))) return
      since = 0
      const next = { number: number + 1, path: ready[number % ready.length]! }
      number += 1
      setShown((before) => [...before.slice(-1), next])
    }, step * 1000)
    return () => {
      stopped = true
      clearInterval(timer)
    }
  }, [all, running])
  return shown
}

/** While a stream opens: the title's pictures across the whole screen, one after the other and each drifting slowly, and low
 *  on the left its logo, faint, lighting up from one end to the other as the stream loads. Under it the episode, and where
 *  the stream comes from, which gives way to something to read when the wait is a long one. Offers Resume when there's
 *  somewhere to resume from. After the apps' opening screen. */
export function ConnectingView({ backdrop, logo, title, line, print, facts = [], pictures = [], sourceKey, progress, resumeAt, leaving, onResume, onStartOver, onTryAnother, onClose, onGone }: {
  backdrop?: string
  logo?: string
  title: string
  line?: string
  /** Where it comes from, the format. Always at least one. */
  print: string[]
  /** Something to read about the title when the wait is a long one. */
  facts?: string[]
  /** What follows `backdrop` (openingPictures). */
  pictures?: string[]
  sourceKey?: string
  /** 0–1 as the stream opens, 'idle' while looking for a source, undefined for none. */
  progress?: number | 'idle'
  resumeAt: number | null
  /** Playback has started: fade out, then `onGone`. */
  leaving: boolean
  onResume: () => void
  onStartOver: () => void
  onTryAnother?: () => void
  onClose: () => void
  onGone: () => void
}) {
  // Slow is per source: trying another one starts the fifteen seconds again.
  const [slowFor, setSlowFor] = useState<string>()
  useEffect(() => {
    if (!sourceKey || leaving) return
    const timer = setTimeout(() => setSlowFor(sourceKey), slowAfter)
    return () => clearTimeout(timer)
  }, [sourceKey, leaving])
  // The fade says when it's over, but a stream that opens at once can have this view arrive already faded, with no fade to
  // end: left at that, it would lie over the player unseen for the whole film.
  const gone = useRef(onGone)
  useEffect(() => {
    gone.current = onGone
  })
  useEffect(() => {
    if (!leaving) return
    const timer = setTimeout(() => gone.current(), goneBy)
    return () => clearTimeout(timer)
  }, [leaving])
  const slow = !!sourceKey && slowFor === sourceKey && resumeAt === null

  // The search before the first source and the source it finds are one wait; another source starts it again. The time
  // taken to answer Resume, or to choose a source, is the viewer's.
  const counting = progress !== undefined && resumeAt === null && !leaving
  const [wait, setWait] = useState<{ source?: string; seconds: number; since: number }>({ seconds: 0, since: 0 })
  if (sourceKey !== wait.source) setWait({ ...wait, source: sourceKey, since: wait.source ? wait.seconds : wait.since })
  useEffect(() => {
    if (!counting) return
    const timer = setInterval(() => setWait((w) => ({ ...w, seconds: w.seconds + step })), step * 1000)
    return () => clearInterval(timer)
  }, [counting])
  const lit = progress === undefined || resumeAt !== null ? undefined : openingLit(progress === 'idle' ? 0 : progress, wait.seconds - wait.since)
  const shown = usePictures(pictures, !leaving)
  const reading = resumeAt === null && !slow ? openingFact(wait.seconds, facts.length) : undefined

  return (
    // While it fades out the player is already running under it: inert, so a key press or a click goes to the player.
    <div className={s.connecting} data-leaving={leaving ? '' : undefined} inert={leaving} onTransitionEnd={(e) => leaving && e.target === e.currentTarget && onGone()}>
      <div className={s.connectingPictures} aria-hidden="true">
        <Artwork className={s.connectingStill} path={backdrop} kind="backdrop" alt="" sizes="100vw" priority />
        {shown.map((picture) => (
          <div key={picture.number} className={s.connectingPicture} data-side={picture.number % 2 ? 'left' : 'right'}>
            <img src={imageURL(picture.path, 1280)} alt="" draggable={false} />
          </div>
        ))}
      </div>
      <div className={s.connectingBody}>
        {/* Two copies, one faint and one that the light uncovers. */}
        <h1 className={s.connectingTitle} data-lighting={lit === undefined ? undefined : ''} style={{ '--lit': lit } as React.CSSProperties}>
          {logo ? <img src={imageURL(logo, 500)} alt={title} /> : <span>{title}</span>}
          {lit !== undefined && <span className={s.connectingLit} aria-hidden="true">{logo ? <img src={imageURL(logo, 500)} alt="" /> : title}</span>}
        </h1>
        {lit !== undefined && <div className="sr-only" role="progressbar" aria-label="Loading" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(lit * 100)} />}
        {line && <p className={s.connectingSub}>{line}</p>}
        <div className={s.connectingFoot}>
          {resumeAt !== null ? (
            <div className={s.resume}>
              <button className="btn btn-primary" onClick={onResume} autoFocus>
                <PlayerIcon name="play" size={18} /> Resume from {clock(resumeAt)}
              </button>
              <button className="btn btn-secondary" onClick={onStartOver} onMouseDown={keepFocus}>
                <PlayerIcon name="history" size={18} /> Start Over
              </button>
            </div>
          ) : reading !== undefined ? (
            <p key={reading} className={s.connectingRead}>
              {facts[reading]}
            </p>
          ) : (
            <>
              <p className={slow ? s.slow : undefined}>{slow ? 'This is taking longer than usual.' : print.join(' · ')}</p>
              {slow && onTryAnother && (
                <button className="btn btn-secondary btn-compact" onClick={onTryAnother}>
                  Try Another Source
                </button>
              )}
            </>
          )}
        </div>
      </div>
      <button className={`btn btn-quiet btn-circle ${s.connectingClose}`} onClick={onClose} aria-label="Close Player">
        <PlayerIcon name="close" size={22} />
      </button>
    </div>
  )
}

export function ErrorView({ message, detail, resumeElsewhere, onTryAnother, onRetry, onClose }: { message: string; detail?: string; resumeElsewhere?: number | null; onTryAnother: () => void; onRetry: () => void; onClose: () => void }) {
  return (
    <div className={s.error} role="alertdialog" aria-labelledby="player-error-title" aria-describedby="player-error-message">
      <span className={s.errorIcon}>
        <PlayerIcon name="alert" size={36} />
      </span>
      <h2 id="player-error-title" className={s.errorTitle}>
        {resumeElsewhere !== undefined ? 'Playback Stopped' : 'Couldn’t Play'}
      </h2>
      <p id="player-error-message" className={s.errorMessage}>
        {message}
      </p>
      <div className={s.errorActions}>
        <button className="btn btn-primary" onClick={onTryAnother} autoFocus>
          {resumeElsewhere === null ? 'Choose Source' : resumeElsewhere ? `Resume at ${clock(resumeElsewhere)} on Another Source` : 'Try Another Source'}
        </button>
        <button className="btn btn-secondary" onClick={onRetry}>
          Try Again
        </button>
        <button className="btn btn-quiet" onClick={onClose}>
          Back
        </button>
      </div>
      {detail && <p className={s.errorDetail}>{detail}</p>}
    </div>
  )
}
