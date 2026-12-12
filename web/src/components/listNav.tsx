import { useCallback, useEffect, useState, type KeyboardEvent, type RefObject } from 'react'
import { Icon } from './Icon'
import s from './listNav.module.css'

const scrollReduced = () => typeof matchMedia !== 'undefined' && matchMedia('(prefers-reduced-motion: reduce)').matches

/** Tracks horizontal overflow on a scrollable row element and returns back/forward state plus a
 *  viewport-chunk scroll helper. */
export function useRowArrows(ref: RefObject<HTMLElement | null>) {
  const [state, setState] = useState({ canBack: false, canForward: false })

  useEffect(() => {
    const el = ref.current
    if (!el) return
    let raf = 0
    const measure = () => {
      raf = 0
      const canBack = el.scrollLeft > 2
      const canForward = el.scrollLeft + el.clientWidth < el.scrollWidth - 2
      setState((prev) => (prev.canBack === canBack && prev.canForward === canForward ? prev : { canBack, canForward }))
    }
    const schedule = () => {
      if (!raf) raf = requestAnimationFrame(measure)
    }
    measure()
    el.addEventListener('scroll', schedule, { passive: true })
    const ro = typeof ResizeObserver !== 'undefined' ? new ResizeObserver(schedule) : undefined
    ro?.observe(el)
    const mo = typeof MutationObserver !== 'undefined' ? new MutationObserver(schedule) : undefined
    mo?.observe(el, { childList: true })
    return () => {
      if (raf) cancelAnimationFrame(raf)
      el.removeEventListener('scroll', schedule)
      ro?.disconnect()
      mo?.disconnect()
    }
  }, [ref])

  const scroll = useCallback(
    (direction: -1 | 1) => {
      const el = ref.current
      if (!el) return
      el.scrollBy({
        left: direction * Math.max(240, el.clientWidth * 0.85),
        behavior: scrollReduced() ? 'auto' : 'smooth',
      })
    },
    [ref],
  )

  return { ...state, scroll }
}

/** Compact circular desktop scroll arrows rendered in section headers whenever a horizontal list overflows. */
export function RowArrows({
  title,
  canBack,
  canForward,
  onScroll,
  className,
}: {
  title: string
  canBack: boolean
  canForward: boolean
  onScroll: (direction: -1 | 1) => void
  className?: string
}) {
  if (!canBack && !canForward) return null
  return (
    <div className={`${s.arrows} ${className ?? ''}`} data-row-arrows="">
      <button type="button" className="btn btn-secondary btn-circle btn-compact" onClick={() => onScroll(-1)} disabled={!canBack} aria-label={`Scroll ${title} back`}>
        <Icon name="chevronLeft" size={16} strokeWidth={2.6} />
      </button>
      <button type="button" className="btn btn-secondary btn-circle btn-compact" onClick={() => onScroll(1)} disabled={!canForward} aria-label={`Scroll ${title} forward`}>
        <Icon name="chevronRight" size={16} strokeWidth={2.6} />
      </button>
    </div>
  )
}

function shouldHandleNav(e: KeyboardEvent<HTMLElement>): boolean {
  if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey) return false
  const target = e.target as HTMLElement | null
  if (!target) return false
  if (target.closest('input, textarea, select, [role="listbox"], [role="menu"]')) return false
  return true
}

function primaryFocusTarget(item: Element): HTMLElement | null {
  return item.querySelector<HTMLElement>('a[href], button:not([disabled]), [tabindex]:not([tabindex="-1"])')
}

export function moveToItem(item: HTMLElement | undefined) {
  if (!item) return
  const target = primaryFocusTarget(item)
  if (!target) return
  target.focus({ preventScroll: true })
  target.scrollIntoView({ behavior: 'instant', block: 'nearest', inline: 'nearest' })
}

/** Handles ArrowLeft / ArrowRight / Home / End across horizontal lists (`<ul>` / `<ol>` of `<li>` items). */
export function onRowKeyDown(e: KeyboardEvent<HTMLElement>) {
  if (!shouldHandleNav(e)) return
  if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight' && e.key !== 'Home' && e.key !== 'End') return
  const list = e.currentTarget
  const currentItem = (document.activeElement as HTMLElement | null)?.closest('li')
  if (!currentItem || !list.contains(currentItem)) return

  const items = [...list.children].filter((el): el is HTMLElement => el instanceof HTMLElement && el.tagName === 'LI' && !!primaryFocusTarget(el))
  const index = items.indexOf(currentItem)
  if (index < 0 || items.length < 2) return

  let next = index
  if (e.key === 'ArrowRight') next = Math.min(items.length - 1, index + 1)
  else if (e.key === 'ArrowLeft') next = Math.max(0, index - 1)
  else if (e.key === 'Home') next = 0
  else if (e.key === 'End') next = items.length - 1

  if (next === index) return
  e.preventDefault()
  moveToItem(items[next])
}

/** Handles 2D grid navigation (ArrowLeft / ArrowRight / ArrowUp / ArrowDown / Home / End) inside poster walls and virtual grids. */
export function onGridKeyDown(
  e: KeyboardEvent<HTMLElement>,
  virtual?: { columns: number; first: number; count: number; reveal: (index: number) => void },
) {
  if (!shouldHandleNav(e)) return
  if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight' && e.key !== 'ArrowUp' && e.key !== 'ArrowDown' && e.key !== 'Home' && e.key !== 'End') return
  const grid = e.currentTarget
  const currentItem = (document.activeElement as HTMLElement | null)?.closest('li')
  if (!currentItem || !grid.contains(currentItem)) return

  const items = [...grid.querySelectorAll<HTMLElement>('li')].filter((el) => !!primaryFocusTarget(el))
  const mountedIndex = items.indexOf(currentItem)
  const first = virtual?.first ?? 0
  const count = virtual?.count ?? items.length
  if (mountedIndex < 0 || count < 2) return
  const index = first + mountedIndex

  let columns = virtual?.columns ?? 0
  if (columns < 1) {
    const firstTop = items[0]!.getBoundingClientRect().top
    columns = Math.max(1, items.filter((el) => Math.abs(el.getBoundingClientRect().top - firstTop) < 6).length)
  }

  let next = index
  if (e.key === 'ArrowRight') next = Math.min(count - 1, index + 1)
  else if (e.key === 'ArrowLeft') next = Math.max(0, index - 1)
  else if (e.key === 'ArrowDown') next = Math.min(count - 1, index + columns)
  else if (e.key === 'ArrowUp') next = Math.max(0, index - columns)
  else if (e.key === 'Home') next = 0
  else if (e.key === 'End') next = count - 1

  if (next === index) return
  e.preventDefault()
  const target = items[next - first]
  if (target) moveToItem(target)
  else virtual?.reveal(next)
}
