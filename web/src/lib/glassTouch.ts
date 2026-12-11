// Liquid Glass answers a finger, as iOS's interactive glass does: pressed, a control swells a little on a spring and
// glows where it is touched, and it settles back when let go. With a mouse, the light on the glass also follows the
// pointer across it. One listener on the document covers every glass surface on the site (glass.css draws the glow and
// the light from the custom properties set here), so a component only has to be glass to answer.

/** How much a pressed piece of glass grows: a button swells, a bar only leans, and a sheet just glows. */
export function swellFor(width: number, height: number): number {
  if (width <= 96 && height <= 96) return 1.08
  if (height <= 72 && width <= 280) return 1.04
  if (height <= 72) return 1.015
  return 1
}

/** A spring that overshoots a touch on the way back, as a CSS easing. */
export const settle = 'linear(0, 0.27 8%, 0.66 18%, 0.94 30%, 1.06 42%, 1.07 50%, 1.03 62%, 0.995 78%, 1)'

/** The glass a press lands on, and the element that moves with it: the glass itself, or the control a GlassMaterial sits
 *  behind (the material is a child that takes no pointer events). */
export function glassAt(target: EventTarget | null): { glass: HTMLElement; host: HTMLElement } | undefined {
  // Duck-typed rather than `instanceof`: a press can land on an SVG icon inside a control, and the tests have no DOM.
  let node = target as HTMLElement | null
  for (let depth = 0; node && depth < 8; depth++, node = node.parentElement) {
    if (!node.classList || !node.querySelector) continue
    if (node.classList.contains('liquid-glass')) return { glass: node, host: node }
    const material = node.querySelector<HTMLElement>(':scope > .liquid-glass')
    if (material) return { glass: material, host: node }
  }
  return undefined
}

let installed = false

export function installGlassTouch() {
  if (installed || typeof document === 'undefined') return
  installed = true
  const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches
  let pressed: { glass: HTMLElement; host: HTMLElement; swell: number; grow?: Animation } | undefined

  const place = (glass: HTMLElement, x: number, y: number, prefix: string, box = glass.getBoundingClientRect()) => {
    glass.style.setProperty(`--${prefix}-x`, `${Math.round(x - box.left)}px`)
    glass.style.setProperty(`--${prefix}-y`, `${Math.round(y - box.top)}px`)
  }

  const release = () => {
    if (!pressed) return
    const { glass, host, swell, grow } = pressed
    pressed = undefined
    glass.removeAttribute('data-touch')
    if (!grow) return
    // From wherever the swell had got to, so a quick tap doesn't jump.
    const from = getComputedStyle(host).scale
    grow.cancel()
    host.animate([{ scale: from === 'none' ? String(swell) : from }, { scale: '1' }], { duration: 340, easing: settle })
  }

  document.addEventListener(
    'pointerdown',
    (event) => {
      if (event.button !== 0) return
      release()
      const found = glassAt(event.target)
      if (!found) return
      const { glass, host } = found
      const box = host.getBoundingClientRect()
      place(glass, event.clientX, event.clientY, 'touch', host === glass ? box : undefined)
      glass.setAttribute('data-touch', '')
      const swell = still() ? 1 : swellFor(box.width, box.height)
      const grow = swell !== 1 && host.animate ? host.animate([{ scale: '1' }, { scale: String(swell) }], { duration: 150, easing: 'cubic-bezier(0.23, 1, 0.32, 1)', fill: 'forwards' }) : undefined
      pressed = { glass, host, swell, grow }
    },
    { capture: true, passive: true },
  )
  // Let go, cancelled, or turned into a scroll of the page: the press is over.
  for (const type of ['pointerup', 'pointercancel', 'scroll']) document.addEventListener(type, release, { capture: true, passive: true })

  // The light follows a mouse across the glass, coalesced to one rAF with cached bounds so mousemoves never thrash layout.
  let lit: HTMLElement | undefined
  let litRect: DOMRect | undefined
  let raf = 0
  let pending: { target: EventTarget | null; x: number; y: number } | undefined
  const invalidateRect = () => {
    litRect = undefined
  }
  document.addEventListener('scroll', invalidateRect, { capture: true, passive: true })
  if (typeof window !== 'undefined') window.addEventListener('resize', invalidateRect, { passive: true })

  const flushLight = () => {
    raf = 0
    const next = pending
    pending = undefined
    if (!next) return
    const found = glassAt(next.target)
    if (lit !== found?.glass) {
      lit?.removeAttribute('data-lit')
      lit = found?.glass
      litRect = lit?.getBoundingClientRect()
      lit?.setAttribute('data-lit', '')
    }
    if (lit) {
      litRect ??= lit.getBoundingClientRect()
      place(lit, next.x, next.y, 'light', litRect)
    }
  }

  document.addEventListener(
    'pointermove',
    (event) => {
      if (event.pointerType !== 'mouse') return
      pending = { target: event.target, x: event.clientX, y: event.clientY }
      if (typeof requestAnimationFrame === 'function') {
        if (!raf) raf = requestAnimationFrame(flushLight)
      } else {
        flushLight()
      }
    },
    { passive: true },
  )
}
