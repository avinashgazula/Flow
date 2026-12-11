import { useCallback, useEffect, useRef, useState } from 'react'

type HitCallback = () => void

let sharedObserver: IntersectionObserver | null = null
const targets = new WeakMap<Element, HitCallback>()

function observer(): IntersectionObserver | undefined {
  if (typeof IntersectionObserver === 'undefined') return undefined
  if (!sharedObserver) {
    sharedObserver = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue
          const cb = targets.get(entry.target)
          if (cb) {
            targets.delete(entry.target)
            sharedObserver?.unobserve(entry.target)
            cb()
          }
        }
      },
      { rootMargin: '400px 200px' },
    )
  }
  return sharedObserver
}

/** True once the element has come within a screen of the viewport, and stays true. Uses one shared
 *  IntersectionObserver across the page so hundreds of cards cost a single observer. */
export function useNearScreen<T extends Element>() {
  const [near, setNear] = useState(false)
  const current = useRef<T | null>(null)

  useEffect(() => {
    return () => {
      const el = current.current
      if (el) {
        targets.delete(el)
        sharedObserver?.unobserve(el)
      }
    }
  }, [])

  const ref = useCallback(
    (el: T | null) => {
      if (current.current && current.current !== el) {
        targets.delete(current.current)
        sharedObserver?.unobserve(current.current)
      }
      current.current = el
      if (!el || near) return
      const obs = observer()
      if (!obs) {
        setNear(true)
        return
      }
      targets.set(el, () => setNear(true))
      obs.observe(el)
    },
    [near],
  )
  return [near, ref] as const
}
