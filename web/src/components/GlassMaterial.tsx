import { useEffect, useId, useRef, useState, type CSSProperties } from 'react'

/** Whether this browser bends the backdrop through an SVG filter. Asked before the lens's module is fetched, so a browser
 *  that can't (Safari parses `url()` in backdrop-filter but draws nothing) never loads it: in WebKit a module arriving
 *  after the page settles could stop a back navigation from happening. */
function canBend(): boolean {
  if (typeof CSS === 'undefined' || !CSS.supports('backdrop-filter', 'url(#a)') || CSS.supports('-webkit-touch-callout', 'none')) return false
  return !/AppleWebKit(?!.*Chrome)/.test(navigator.userAgent)
}

/** The glass behind a floating control. It draws as `.liquid-glass` from the first paint; after the page settles, a
 *  browser that can bend its backdrop (see glassLens.ts) also gets the lens at the rim, drawn for this size and redrawn
 *  when the control changes size. */
export function GlassMaterial({ className }: { className?: string }) {
  const ref = useRef<HTMLSpanElement>(null)
  const id = `glass-lens-${useId().replace(/[^a-z0-9]/gi, '')}`
  const [lens, setLens] = useState<{ href: string; scale: number }>()

  useEffect(() => {
    const element = ref.current
    if (!element || !canBend() || matchMedia('(prefers-reduced-transparency: reduce), (prefers-contrast: more)').matches) return
    let alive = true
    let observer: ResizeObserver | undefined
    // A page that is closing can fail to load the module; the glass simply goes without its lens.
    const start = () =>
      void import('../lib/glassLens').then((lens) => {
        if (!alive || !lens) return
        const { lensFor, lensMap } = lens
        const draw = () => {
          const { width, height } = element.getBoundingClientRect()
          if (width < 8 || height < 8) return
          const radius = parseFloat(getComputedStyle(element).borderTopLeftRadius) || height / 2
          const shape = lensFor(Math.round(width), Math.round(height), Math.min(radius, height / 2))
          const href = lensMap(shape)
          if (href) setLens({ href, scale: shape.depth * 2 })
        }
        draw()
        observer = new ResizeObserver(draw)
        observer.observe(element)
      }, () => {})
    // The lens is a finish, not the material: it waits until the page can be used.
    const idle = window.requestIdleCallback ? window.requestIdleCallback(start, { timeout: 1500 }) : window.setTimeout(start, 500)
    return () => {
      alive = false
      observer?.disconnect()
      if (window.cancelIdleCallback) window.cancelIdleCallback(idle)
      else window.clearTimeout(idle)
    }
  }, [])

  return (
    <span ref={ref} className={`${className ?? ''} liquid-glass`} aria-hidden="true"
      style={lens ? ({ '--glass-lens': `url(#${id})` } as CSSProperties) : undefined}>
      {lens && (
        <svg width="0" height="0" style={{ position: 'absolute' }} focusable="false">
          <filter id={id} x="0%" y="0%" width="100%" height="100%" colorInterpolationFilters="sRGB">
            <feImage href={lens.href} x="0%" y="0%" width="100%" height="100%" preserveAspectRatio="none" result="lens" />
            <feDisplacementMap in="SourceGraphic" in2="lens" scale={lens.scale} xChannelSelector="R" yChannelSelector="G" />
          </filter>
        </svg>
      )}
    </span>
  )
}
