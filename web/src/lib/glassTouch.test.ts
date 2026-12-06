import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { glassAt, swellFor } from './glassTouch'

/** Just enough of an element for the glass: classes, a parent, a child material, a box, attributes and animations. */
function element(classes: string[], box = { left: 0, top: 0, width: 44, height: 44 }) {
  const attributes = new Map<string, string>()
  const style = new Map<string, string>()
  const animations: { keyframes: Keyframe[]; options: KeyframeAnimationOptions; cancelled: boolean }[] = []
  const el = {
    classList: { contains: (c: string) => classes.includes(c) },
    parentElement: null as unknown,
    children: [] as unknown[],
    querySelector: (selector: string) => (selector === ':scope > .liquid-glass' ? (el.children as { classList: { contains(c: string): boolean } }[]).find((c) => c.classList.contains('liquid-glass')) ?? null : null),
    getBoundingClientRect: () => ({ ...box, right: box.left + box.width, bottom: box.top + box.height }),
    setAttribute: (name: string, value: string) => attributes.set(name, value),
    removeAttribute: (name: string) => attributes.delete(name),
    style: { setProperty: (name: string, value: string) => style.set(name, value) },
    animate: (keyframes: Keyframe[], options: KeyframeAnimationOptions) => {
      const animation = { keyframes, options, cancelled: false }
      animations.push(animation)
      return { cancel: () => (animation.cancelled = true) }
    },
    attributes,
    styles: style,
    animations,
  }
  return el
}

describe('swellFor', () => {
  it('swells a button, leans a bar, and leaves a sheet still', () => {
    expect(swellFor(44, 44)).toBe(1.08)
    expect(swellFor(200, 54)).toBe(1.04)
    expect(swellFor(360, 56)).toBe(1.015)
    expect(swellFor(380, 420)).toBe(1)
  })
})

describe('glassAt', () => {
  it('finds glass the press landed on, or the control a material sits behind', () => {
    const glass = element(['liquid-glass'])
    const icon = element([])
    icon.parentElement = glass
    expect(glassAt(icon as unknown as EventTarget)).toEqual({ glass, host: glass })

    const bar = element(['capsule'])
    const material = element(['material', 'liquid-glass'])
    bar.children.push(material)
    const link = element(['cell'])
    link.parentElement = bar
    expect(glassAt(link as unknown as EventTarget)).toEqual({ glass: material, host: bar })
  })

  it('finds nothing outside glass', () => {
    expect(glassAt(element([]) as unknown as EventTarget)).toBeUndefined()
    expect(glassAt(null)).toBeUndefined()
  })
})

describe('installGlassTouch', () => {
  const listeners = new Map<string, ((event: unknown) => void)[]>()
  let reduce = false
  let scale = '1.08'

  beforeEach(() => {
    vi.resetModules()
    listeners.clear()
    reduce = false
    vi.stubGlobal('document', { addEventListener: (type: string, fn: (event: unknown) => void) => listeners.set(type, [...(listeners.get(type) ?? []), fn]) })
    vi.stubGlobal('matchMedia', () => ({ matches: reduce }))
    vi.stubGlobal('getComputedStyle', () => ({ scale }))
  })
  afterEach(() => vi.unstubAllGlobals())

  const fire = (type: string, event: object) => listeners.get(type)?.forEach((fn) => fn(event))
  const install = async () => (await import('./glassTouch')).installGlassTouch()

  it('glows where the glass is pressed, swells it, and settles it back from where it got to', async () => {
    await install()
    const glass = element(['liquid-glass'], { left: 100, top: 50, width: 44, height: 44 })
    fire('pointerdown', { button: 0, target: glass, clientX: 110, clientY: 70 })
    expect(glass.attributes.has('data-touch')).toBe(true)
    expect(glass.styles.get('--touch-x')).toBe('10px')
    expect(glass.styles.get('--touch-y')).toBe('20px')
    expect(glass.animations[0]!.keyframes).toEqual([{ scale: '1' }, { scale: '1.08' }])

    scale = '1.05'
    fire('pointerup', {})
    expect(glass.attributes.has('data-touch')).toBe(false)
    expect(glass.animations[0]!.cancelled).toBe(true)
    expect(glass.animations[1]!.keyframes).toEqual([{ scale: '1.05' }, { scale: '1' }])
  })

  it('only glows with reduced motion, and ignores a press that is not the main button or not on glass', async () => {
    reduce = true
    await install()
    const glass = element(['liquid-glass'])
    fire('pointerdown', { button: 0, target: glass, clientX: 0, clientY: 0 })
    expect(glass.attributes.has('data-touch')).toBe(true)
    expect(glass.animations).toHaveLength(0)
    fire('scroll', {})
    expect(glass.attributes.has('data-touch')).toBe(false)

    const other = element(['liquid-glass'])
    fire('pointerdown', { button: 2, target: other, clientX: 0, clientY: 0 })
    expect(other.attributes.has('data-touch')).toBe(false)
    expect(() => fire('pointerdown', { button: 0, target: element([]), clientX: 0, clientY: 0 })).not.toThrow()
  })

  it('moves the light with a mouse from one pane to the next, and not with a finger', async () => {
    await install()
    const one = element(['liquid-glass'], { left: 0, top: 0, width: 200, height: 54 })
    const two = element(['liquid-glass'], { left: 300, top: 0, width: 200, height: 54 })
    fire('pointermove', { pointerType: 'touch', target: one, clientX: 5, clientY: 5 })
    expect(one.attributes.has('data-lit')).toBe(false)
    fire('pointermove', { pointerType: 'mouse', target: one, clientX: 40, clientY: 12 })
    expect(one.attributes.has('data-lit')).toBe(true)
    expect(one.styles.get('--light-x')).toBe('40px')
    fire('pointermove', { pointerType: 'mouse', target: two, clientX: 350, clientY: 20 })
    expect(one.attributes.has('data-lit')).toBe(false)
    expect(two.attributes.has('data-lit')).toBe(true)
    expect(two.styles.get('--light-x')).toBe('50px')
    fire('pointermove', { pointerType: 'mouse', target: element([]), clientX: 0, clientY: 0 })
    expect(two.attributes.has('data-lit')).toBe(false)
  })

  it('installs once', async () => {
    const mod = await import('./glassTouch')
    mod.installGlassTouch()
    mod.installGlassTouch()
    expect(listeners.get('pointerdown')).toHaveLength(1)
  })
})
