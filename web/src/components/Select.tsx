import { useCallback, useEffect, useId, useLayoutEffect, useRef, useState, type CSSProperties } from 'react'
import { createPortal } from 'react-dom'
import { Icon } from './Icon'
import { menuOrigin, nextItem, placeMenu } from './menuPlace'
import s from './Select.module.css'

export interface SelectOption<T extends string | number = string> {
  value: T
  label: string
}

export type SelectVariant = 'field' | 'pill' | 'heading'

export interface SelectProps<T extends string | number = string> {
  options: readonly SelectOption<T>[]
  value: T
  onChange: (value: T) => void
  label: string
  id?: string
  disabled?: boolean
  className?: string
  variant?: SelectVariant
  compact?: boolean
  blurOnPointerPick?: boolean
}

const initialStyle: CSSProperties = { left: 0, top: 0, visibility: 'hidden' }

/** A shared custom Select built on Marquee's elevated glass menu primitive, matching Switch, Slider,
 *  and ContextMenu across Settings, Explore, Library, Person, Episodes, and the fullscreen player. */
export function Select<T extends string | number = string>({
  options,
  value,
  onChange,
  label,
  id,
  disabled,
  className,
  variant = 'field',
  compact,
  blurOnPointerPick,
}: SelectProps<T>) {
  const trigger = useRef<HTMLButtonElement>(null)
  const anchorRect = useRef<DOMRect | null>(null)
  const list = useRef<HTMLDivElement>(null)
  const listId = useId()
  const [open, setOpen] = useState(false)
  const [still, setStill] = useState(false)
  const [activeIndex, setActiveIndex] = useState(-1)
  const [placed, setPlaced] = useState<{ left: number; top: number; origin: string; minWidth: number } | null>(null)
  const byPointer = useRef(false)
  const typeBuffer = useRef('')
  const typeTimer = useRef(0)

  const selectedIndex = options.findIndex((o) => o.value === value)
  const current = selectedIndex >= 0 ? options[selectedIndex] : options[0]

  const close = useCallback((returnFocus = false) => {
    typeBuffer.current = ''
    window.clearTimeout(typeTimer.current)
    setOpen(false)
    setPlaced(null)
    if (returnFocus) trigger.current?.focus({ preventScroll: true })
  }, [])

  const openMenu = useCallback(
    (keyboard: boolean, startIndex?: number) => {
      if (disabled || options.length === 0) return
      byPointer.current = !keyboard
      setStill(keyboard)
      const fallback = selectedIndex >= 0 ? selectedIndex : 0
      setActiveIndex(startIndex ?? fallback)
      setPlaced(null)
      setOpen(true)
    },
    [disabled, options.length, selectedIndex],
  )

  const pick = useCallback(
    (index: number) => {
      const option = options[index]
      if (!option) return
      const pointerPick = byPointer.current
      close(!pointerPick || !blurOnPointerPick)
      if (pointerPick && blurOnPointerPick) trigger.current?.blur()
      if (option.value !== value) onChange(option.value)
    },
    [blurOnPointerPick, close, onChange, options, value],
  )

  const place = useCallback(() => {
    if (!list.current || !trigger.current) return
    const anchor = trigger.current.getBoundingClientRect()
    anchorRect.current = anchor
    const box = list.current.getBoundingClientRect()
    const minWidth = Math.max(variant === 'heading' ? 168 : 180, Math.round(anchor.width))
    const size = { width: Math.max(box.width, minWidth), height: box.height }
    const at = placeMenu(anchor, size, { width: window.innerWidth, height: window.innerHeight })
    const origin = menuOrigin(anchor, at, size)
    setPlaced({ ...at, origin: `${origin.x}px ${origin.y}px`, minWidth })
  }, [variant])

  useLayoutEffect(() => {
    if (open) place()
  }, [open, place, options.length])

  useLayoutEffect(() => {
    if (!open || !placed || !list.current) return
    const buttons = list.current.querySelectorAll<HTMLElement>('[role="option"]')
    const target = buttons[activeIndex >= 0 ? activeIndex : 0]
    if (!target) return
    target.scrollIntoView({ block: 'nearest' })
    target.focus({ preventScroll: true })
  }, [open, placed, activeIndex])

  useEffect(() => {
    if (!open) return
    const outside = (e: Event) => {
      const target = e.target as Node
      if (!list.current?.contains(target) && !trigger.current?.contains(target)) close(false)
    }
    const dismiss = () => close(list.current?.contains(document.activeElement))
    // A scroll the viewer makes puts the menu away. The page can also move by itself just after it opens (going to a
    // section of Settings, a picture arriving above): then the menu goes with its button.
    let byHand = false
    const scrolling = (e: Event) => {
      if (!list.current?.contains(e.target as Node)) byHand = true
    }
    // Ignore the list's own scroll and unrelated scrollers (e.g. a poster row).
    const onScroll = (e: Event) => {
      if (!(e.target instanceof Node) || !trigger.current || !e.target.contains(trigger.current)) return
      // Focusing the trigger may have queued a scroll before the menu opened.
      const rect = trigger.current.getBoundingClientRect()
      if (rect.top !== anchorRect.current?.top || rect.left !== anchorRect.current?.left) {
        if (byHand || rect.bottom < 0 || rect.top > window.innerHeight) dismiss()
        else place()
      }
    }
    document.addEventListener('scroll', onScroll, true)
    document.addEventListener('wheel', scrolling, { capture: true, passive: true })
    document.addEventListener('touchmove', scrolling, { capture: true, passive: true })
    document.addEventListener('pointerdown', outside, true)
    window.addEventListener('resize', dismiss)
    return () => {
      document.removeEventListener('scroll', onScroll, true)
      document.removeEventListener('wheel', scrolling, true)
      document.removeEventListener('touchmove', scrolling, true)
      document.removeEventListener('pointerdown', outside, true)
      window.removeEventListener('resize', dismiss)
    }
  }, [open, close, place])

  useEffect(() => () => window.clearTimeout(typeTimer.current), [])

  const onTriggerKeyDown = (e: React.KeyboardEvent<HTMLButtonElement>) => {
    if (disabled || options.length === 0) return
    if (e.key === 'ArrowDown' || e.key === 'Enter' || e.key === ' ') {
      e.preventDefault()
      openMenu(true, selectedIndex >= 0 ? selectedIndex : 0)
    } else if (e.key === 'ArrowUp') {
      e.preventDefault()
      openMenu(true, selectedIndex >= 0 ? selectedIndex : options.length - 1)
    }
  }

  const onListKeyDown = (e: React.KeyboardEvent<HTMLDivElement>) => {
    if (e.key === 'Escape') {
      e.preventDefault()
      e.stopPropagation()
      return close(true)
    }
    // The portal is at the end of the document. Restore the trigger before the
    // browser or enclosing focus trap resolves the next (or previous) tab stop.
    if (e.key === 'Tab') return close(true)

    byPointer.current = false
    const buttons = [...(list.current?.querySelectorAll<HTMLElement>('[role="option"]') ?? [])]
    const currentFocus = buttons.indexOf(document.activeElement as HTMLElement)

    if (e.key === 'Enter' || e.key === ' ') {
      if (currentFocus >= 0) {
        e.preventDefault()
        e.stopPropagation()
        pick(currentFocus)
      }
      return
    }

    const to = nextItem(currentFocus, e.key, buttons.length)
    if (to !== undefined) {
      e.preventDefault()
      e.stopPropagation()
      setActiveIndex(to)
      return
    }

    if (e.key.length === 1 && !e.metaKey && !e.ctrlKey && !e.altKey) {
      e.preventDefault()
      typeBuffer.current = `${typeBuffer.current}${e.key.toLowerCase()}`
      window.clearTimeout(typeTimer.current)
      typeTimer.current = window.setTimeout(() => {
        typeBuffer.current = ''
      }, 450)
      const q = typeBuffer.current
      const start = Math.max(0, currentFocus + 1)
      const after = options.findIndex((o, i) => i >= start && o.label.toLowerCase().startsWith(q))
      const match = after >= 0 ? after : options.findIndex((o) => o.label.toLowerCase().startsWith(q))
      if (match >= 0) setActiveIndex(match)
    }
  }

  const portalRoot = (typeof document !== 'undefined' && document.fullscreenElement) || (typeof document !== 'undefined' ? document.body : null)

  return (
    <>
      <button
        ref={trigger}
        id={id}
        type="button"
        role="combobox"
        aria-label={label}
        aria-haspopup="listbox"
        aria-expanded={open}
        aria-controls={open ? listId : undefined}
        data-select=""
        data-variant={variant}
        data-compact={compact ? '' : undefined}
        data-value={String(value)}
        disabled={disabled}
        className={`${s.trigger} ${className ?? ''}`}
        onClick={(e) => {
          if (open) close(false)
          else openMenu(e.detail === 0)
        }}
        onKeyDown={onTriggerKeyDown}
      >
        <span className={s.value}>{current?.label ?? String(value)}</span>
        <Icon name="chevronDown" size={variant === 'heading' ? 18 : 14} strokeWidth={2.6} className={s.chevron} />
      </button>
      {open &&
        portalRoot &&
        createPortal(
          <div
            ref={list}
            id={listId}
            role="listbox"
            aria-label={label}
            className={s.menu}
            data-placed={placed && !still ? '' : undefined}
            style={
              placed
                ? { left: placed.left, top: placed.top, transformOrigin: placed.origin, minWidth: placed.minWidth }
                : initialStyle
            }
            onKeyDown={onListKeyDown}
          >
            {options.map((o, index) => {
              const selected = o.value === value
              return (
                <button
                  key={String(o.value)}
                  type="button"
                  role="option"
                  aria-selected={selected}
                  tabIndex={-1}
                  className={s.option}
                  onClick={() => pick(index)}
                >
                  <span className={s.optionLabel}>{o.label}</span>
                  {selected && <Icon name="check" size={15} strokeWidth={2.6} className={s.check} />}
                </button>
              )
            })}
          </div>,
          portalRoot,
        )}
    </>
  )
}
