import { useRef } from 'react'
import { applyUpdate, dismissUpdate } from '../lib/pwa/update'
import { Icon } from './Icon'
import s from './Notices.module.css'

/** Two quiet notes about the app itself: one while the browser has no connection, and one when a new version
 *  has downloaded and waits for a reload. The update note can be dismissed by button or 1:1 swipe. */
export default function NoticeStack({ online, updateReady }: { online: boolean; updateReady: boolean }) {
  const swipe = useRef<{ id: number; x0: number; y0: number; t0: number; moved: boolean; reduced: boolean } | null>(null)

  const onDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!e.isPrimary || e.button !== 0 || (e.target as Element).closest('button')) return
    swipe.current = { id: e.pointerId, x0: e.clientX, y0: e.clientY, t0: e.timeStamp, moved: false, reduced: matchMedia('(prefers-reduced-motion: reduce)').matches }
  }
  const onMove = (e: React.PointerEvent<HTMLDivElement>) => {
    const d = swipe.current
    if (!d || d.id !== e.pointerId) return
    const dx = e.clientX - d.x0
    const dy = e.clientY - d.y0
    if (!d.moved) {
      if (Math.hypot(dx, dy) < 6) return
      d.moved = true
      e.currentTarget.setPointerCapture(e.pointerId)
      if (!d.reduced) e.currentTarget.setAttribute('data-swiping', '')
    }
    if (d.reduced) return
    // Downward or leftward swipes move 1:1; opposite directions give with capped tension.
    const x = dx < 0 ? dx : dx / (1.5 + dx / 20)
    const y = dy > 0 ? dy : dy / (1.5 + -dy / 20)
    const tx = Math.abs(dx) >= Math.abs(dy) ? x : 0
    const ty = Math.abs(dy) > Math.abs(dx) ? y : 0
    e.currentTarget.style.translate = `${tx}px ${ty}px`
    e.currentTarget.style.opacity = String(Math.max(0.25, 1 - Math.max(-dx, dy, 0) / 160))
  }
  const onUp = (e: React.PointerEvent<HTMLDivElement>) => {
    const d = swipe.current
    if (!d || d.id !== e.pointerId) return
    swipe.current = null
    if (!d.moved) return
    const el = e.currentTarget
    el.removeAttribute('data-swiping')
    const dist = Math.max(-(e.clientX - d.x0), e.clientY - d.y0, 0)
    const dt = Math.max(1, e.timeStamp - d.t0)
    if (e.type === 'pointerup' && (dist >= 45 || dist / dt >= 0.11)) {
      el.style.opacity = '0'
      dismissUpdate()
      return
    }
    el.style.translate = ''
    el.style.opacity = ''
  }

  return (
    <div className={s.stack}>
      {!online && (
        <p className={s.note} role="status">
          You’re offline. Marquee needs a connection to reach your sources.
        </p>
      )}
      {updateReady && (
        <div className={s.note} role="status" onPointerDown={onDown} onPointerMove={onMove} onPointerUp={onUp} onPointerCancel={onUp}>
          <span className={s.text}>Marquee was updated.</span>
          <button type="button" className="btn btn-secondary btn-compact" onClick={applyUpdate}>
            Reload
          </button>
          <button type="button" className="btn btn-quiet btn-circle btn-compact" onClick={dismissUpdate} aria-label="Dismiss">
            <Icon name="close" size={16} strokeWidth={2.4} />
          </button>
        </div>
      )}
    </div>
  )
}
