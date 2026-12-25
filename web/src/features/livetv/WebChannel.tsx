import { useEffect, useRef } from 'react'
import { Icon } from '../../components/Icon'
import type { Channel } from '../../lib/livetv/types'
import { canFrame, pageOf } from '../../lib/livetv/webChannel'
import { neighbour } from './logic'
import s from './WebChannel.module.css'

/** A channel that is a web page, in a frame that is kept to itself: it can run and go full screen, and can't open windows, move
 *  this page, download, or reach anything of Marquee's. Many sites refuse to be framed and a browser doesn't say so, which is
 *  why the way out to the browser is always there. */
export function WebChannel({ channel, lineup, onTune, onClose }: { channel: Channel; lineup: Channel[]; onTune: (channel: Channel) => void; onClose: () => void }) {
  const root = useRef<HTMLDivElement>(null)
  const page = pageOf(channel)
  const framed = canFrame(page)
  const host = new URL(page).hostname
  const zap = (offset: number) => {
    const next = neighbour(lineup, channel.id, offset)
    if (next && next.id !== channel.id) onTune(next)
  }

  useEffect(() => {
    const { overflow } = document.body.style
    document.body.style.overflow = 'hidden'
    root.current?.focus({ preventScroll: true })
    return () => {
      document.body.style.overflow = overflow
    }
  }, [])

  const open = (className: string) => (
    <a className={className} href={page} target="_blank" rel="noopener noreferrer">
      Open in Browser
    </a>
  )

  return (
    <div ref={root} className={s.root} data-theme="dark" tabIndex={-1} role="region" aria-label={`Web channel: ${channel.name}`} onKeyDown={(e) => e.key === 'Escape' && onClose()}>
      <div className={s.bar}>
        <button type="button" className={s.back} onClick={onClose} aria-label="Back to the guide" title="Back (Esc)">
          <Icon name="chevronLeft" size={20} strokeWidth={2.2} /> Guide
        </button>
        <p className={s.name}>{channel.name}</p>
        {lineup.length > 1 && (
          <div className={s.zap}>
            <button type="button" className={s.icon} onClick={() => zap(-1)} aria-label="Previous Channel" title="Previous Channel">
              <Icon name="chevronUp" size={22} strokeWidth={2} />
            </button>
            <button type="button" className={s.icon} onClick={() => zap(1)} aria-label="Next Channel" title="Next Channel">
              <Icon name="chevronDown" size={22} strokeWidth={2} />
            </button>
          </div>
        )}
        {framed && open('btn btn-secondary')}
      </div>
      {framed ? (
        <>
          <iframe
            key={page}
            className={s.frame}
            src={page}
            title={channel.name}
            sandbox="allow-scripts allow-same-origin allow-forms allow-presentation"
            allow="autoplay; fullscreen; encrypted-media; picture-in-picture"
            referrerPolicy="strict-origin"
          />
          <p className={s.note}>Nothing showing? {host} may not allow being opened inside another site. Use Open in Browser.</p>
        </>
      ) : (
        <div className={s.away}>
          <h2 className={s.title}>Watch This One in Your Browser</h2>
          <p className={s.message}>{channel.name} is a web page that can’t be opened inside Marquee. It opens in a new tab.</p>
          {open('btn btn-primary')}
        </div>
      )}
    </div>
  )
}
