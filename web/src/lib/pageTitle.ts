import { useEffect } from 'react'

export const siteTitle = 'Marquee'

/** Names the browser tab, its history entry and its bookmark after the page, and gives the plain name back when the page
 *  goes. Nothing changes while the name is still unknown. */
export function usePageTitle(name: string | undefined) {
  useEffect(() => {
    if (!name) return
    document.title = `${name} – ${siteTitle}`
    return () => void (document.title = siteTitle)
  }, [name])
}
