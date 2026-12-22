import { useCallback, useEffect, useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react'
import { createPortal } from 'react-dom'
import { Icon, type IconName } from './Icon'
import { drifted, menuOrigin, nextItem, placeMenu, pointAnchor, pressMs, type Anchor } from './menuPlace'
import s from './ContextMenu.module.css'

/* A glass menu for an item in a list, reached three ways: a More button (shown on hover or focus), a right-click, and a long press. The button is a real tab stop, so the keyboard has
   it too. The menu is a `menu` with arrow keys, Home and End, Escape to close and give focus back, and it closes
   on any outside press, scroll or resize. It opens beside the card it belongs to, which is the nearest list item.
   The source picker's rows use the same panel and triggers without a button (see MenuPanel, useMenuTriggers). */

export interface MenuItem {
  id: string
  label: string
  icon?: IconName
  /** A drawing of its own, for an action the icon set (which every page carries) has no glyph for. */
  glyph?: ReactNode
  destructive?: boolean
  dividerBefore?: boolean
  /** `card` is the item the menu belongs to, for an action that is the card's own (its link). */
  onSelect: (card: HTMLElement | null) => void
}

/** Calls `onOpen` for a right-click (or the keyboard's menu key, which reports no position: `keyAnchor` says where
 *  then) and for a long press, anywhere in the host. The lift of the finger after a long press must not also open
 *  whatever is under it, so the next click is swallowed. */
export function useMenuTriggers(host: () => Element | null | undefined, onOpen: (anchor: Anchor, target: Element) => void, keyAnchor: (target: Element) => Anchor) {
  const latest = useRef({ onOpen, keyAnchor })
  latest.current = { onOpen, keyAnchor }
  useEffect(() => {
    const el = host()
    if (!el) return
    let timer = 0
    let from = { x: 0, y: 0 }
    let swallow = false
    const stop = () => window.clearTimeout(timer)
    const onContext = (e: Event) => {
      const m = e as MouseEvent
      const target = m.target as Element
      if (target.closest('[role="menu"]')) return
      m.preventDefault()
      latest.current.onOpen(m.clientX === 0 && m.clientY === 0 ? latest.current.keyAnchor(target) : pointAnchor(m.clientX, m.clientY), target)
    }
    const onDown = (e: Event) => {
      const p = e as PointerEvent
      const target = p.target as Element
      if (p.pointerType === 'mouse' || target.closest('button')) return
      from = { x: p.clientX, y: p.clientY }
      stop()
      timer = window.setTimeout(() => {
        swallow = true
        latest.current.onOpen(pointAnchor(from.x, from.y), target)
        window.setTimeout(() => (swallow = false), 600)
      }, pressMs)
    }
    const onMove = (e: Event) => {
      const p = e as PointerEvent
      if (drifted(from, { x: p.clientX, y: p.clientY })) stop()
    }
    const onClick = (e: Event) => {
      if (!swallow) return
      e.preventDefault()
      e.stopPropagation()
      swallow = false
    }
    el.addEventListener('contextmenu', onContext)
    el.addEventListener('pointerdown', onDown)
    el.addEventListener('pointermove', onMove)
    el.addEventListener('pointerup', stop)
    el.addEventListener('pointercancel', stop)
    el.addEventListener('click', onClick, true)
    return () => {
      stop()
      el.removeEventListener('contextmenu', onContext)
      el.removeEventListener('pointerdown', onDown)
      el.removeEventListener('pointermove', onMove)
      el.removeEventListener('pointerup', stop)
      el.removeEventListener('pointercancel', stop)
      el.removeEventListener('click', onClick, true)
    }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
}

/** The open menu: in a portal over everything, put where it fits once measured, first item focused, arrow keys, Escape,
 *  closed by any outside press, scroll or resize. `keep` is the control that opened it, whose own press toggles it. */
export function MenuPanel({ label, items, anchor, onClose, keep, card, still }: { label: string; items: MenuItem[]; anchor: Anchor; onClose: (giveFocusBack?: boolean) => void; keep?: RefObject<Element | null>; card?: () => HTMLElement | null; /** Opened from the keyboard: it is just there, with no growing in. */ still?: boolean }) {
  const menu = useRef<HTMLDivElement>(null)
  const [at, setAt] = useState<{ left: number; top: number; origin: string } | null>(null)

  // Once drawn, measure the menu and put it where it fits.
  useLayoutEffect(() => {
    if (!menu.current) return
    const box = menu.current.getBoundingClientRect()
    const size = { width: box.width, height: box.height }
    const placed = placeMenu(anchor, size, { width: window.innerWidth, height: window.innerHeight })
    const origin = menuOrigin(anchor, placed, size)
    setAt({ ...placed, origin: `${origin.x}px ${origin.y}px` })
  }, [anchor])

  // A hidden element can't take focus, so the first item waits until the menu is in place.
  useLayoutEffect(() => {
    if (at && !menu.current?.contains(document.activeElement)) menu.current?.querySelector<HTMLElement>('[role="menuitem"]')?.focus({ preventScroll: true })
  }, [at])

  useEffect(() => {
    const outside = (e: Event) => {
      const t = e.target as Node
      if (!menu.current?.contains(t) && !keep?.current?.contains(t)) onClose()
    }
    // Focusing a lower card can queue a scroll event before the menu opens.
    // What matters is whether the anchor moved after the menu was placed. A scroll the viewer makes puts the menu away; when
    // the page moves by itself (reviews or pictures arriving above) the menu goes with its button.
    const anchorElement = keep?.current ?? card?.()
    let last = anchorElement?.getBoundingClientRect()
    let byHand = false
    const scrolling = (e: Event) => {
      if (!menu.current?.contains(e.target as Node)) byHand = true
    }
    const away = (e: Event) => {
      if (menu.current?.contains(e.target as Node)) return
      const position = anchorElement?.getBoundingClientRect()
      if (!last || !position || !anchorElement?.isConnected) return onClose()
      const x = position.left - last.left
      const y = position.top - last.top
      if (Math.abs(x) <= 1 && Math.abs(y) <= 1) return
      if (byHand || position.bottom < 0 || position.top > window.innerHeight) return onClose()
      last = position
      setAt((was) => was && { ...was, left: was.left + x, top: was.top + y })
    }
    const resize = () => onClose()
    document.addEventListener('pointerdown', outside, true)
    window.addEventListener('scroll', away, true)
    window.addEventListener('wheel', scrolling, { capture: true, passive: true })
    window.addEventListener('touchmove', scrolling, { capture: true, passive: true })
    window.addEventListener('resize', resize)
    return () => {
      document.removeEventListener('pointerdown', outside, true)
      window.removeEventListener('scroll', away, true)
      window.removeEventListener('wheel', scrolling, true)
      window.removeEventListener('touchmove', scrolling, true)
      window.removeEventListener('resize', resize)
    }
  }, [onClose, keep, card])

  // The menu's keys are its own: a sheet behind it (the source picker closes on Escape) must not hear them.
  const onKey = (e: React.KeyboardEvent) => {
    if (e.key === 'Escape') {
      e.preventDefault()
      e.stopPropagation()
      return onClose(true)
    }
    if (e.key === 'Tab') return onClose()
    const buttons = [...(menu.current?.querySelectorAll<HTMLElement>('[role="menuitem"]') ?? [])]
    const to = nextItem(buttons.indexOf(document.activeElement as HTMLElement), e.key, buttons.length)
    if (to === undefined) return
    e.preventDefault()
    e.stopPropagation()
    buttons[to]?.focus()
  }

  return createPortal(
    <div ref={menu} role="menu" aria-label={label} className={s.menu} data-placed={at && !still ? '' : undefined} style={at ? { left: at.left, top: at.top, transformOrigin: at.origin } : { left: 0, top: 0, visibility: 'hidden' }} onKeyDown={onKey}>
      {items.map((item) => (
        <div key={item.id}>
          {item.dividerBefore && <div className={s.divider} role="separator" />}
          <button
            type="button"
            role="menuitem"
            tabIndex={-1}
            className={s.item}
            data-destructive={item.destructive ? '' : undefined}
            onClick={() => {
              const host = card?.() ?? null
              onClose(true)
              item.onSelect(host)
            }}
          >
            {item.glyph ?? (item.icon && <Icon name={item.icon} size={17} />)}
            <span>{item.label}</span>
          </button>
        </div>
      ))}
    </div>,
    document.body,
  )
}

/** What the menu belongs to: an <li>, or a virtualised row with the role. */
const host = 'li, [role="listitem"]'

export default function ContextMenu({ label, items, className }: { label: string; items: MenuItem[]; className?: string }) {
  const trigger = useRef<HTMLButtonElement>(null)
  const [open, setOpen] = useState<Anchor | null>(null)
  const [byKey, setByKey] = useState(false)

  const close = useCallback((giveFocusBack = false) => {
    setOpen(null)
    if (giveFocusBack) trigger.current?.focus({ preventScroll: true })
  }, [])

  // The card is the menu's other trigger: a right-click on it, or a long press with a finger.
  useMenuTriggers(
    () => trigger.current?.closest(host),
    (anchor) => setOpen(anchor),
    () => trigger.current!.getBoundingClientRect(),
  )

  return (
    <>
      <button
        ref={trigger}
        type="button"
        className={`${s.trigger} ${className ?? ''}`}
        aria-label={label}
        aria-haspopup="menu"
        aria-expanded={open !== null}
        onClick={(event) => {
          if (open) return close()
          // A click with no pointer (Enter or Space) opens it without the grow: keys are pressed too often to wait on it.
          setByKey(event.detail === 0)
          setOpen(trigger.current!.getBoundingClientRect())
        }}
      >
        <Icon name="more" size={18} strokeWidth={2.6} />
      </button>
      {open && <MenuPanel label={label} items={items} anchor={open} onClose={close} keep={trigger} card={() => trigger.current?.closest<HTMLElement>(host) ?? null} still={byKey} />}
    </>
  )
}
