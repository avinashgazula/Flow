import { useRouter } from '@tanstack/react-router'
import { useEffect, useState } from 'react'
import { tabs } from '../lib/tabs'
import s from './Loading.module.css'

/** A code-only navigation can keep the previous outlet mounted until its chunk arrives.
 * Observe committed navigation intent here, so prefetches never show a loading screen. */
export function useLoadingTab() {
  const router = useRouter()
  const [path, setPath] = useState<string>()
  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined
    const clear = () => {
      clearTimeout(timer)
      setPath(undefined)
    }
    const start = router.subscribe('onBeforeNavigate', ({ pathChanged, toLocation }) => {
      clear()
      if (!pathChanged || !tabs.some((tab) => tab.to === toLocation.pathname)) return
      timer = setTimeout(() => setPath(toLocation.pathname), 120)
    })
    const finish = router.subscribe('onLoad', clear)
    return () => {
      clearTimeout(timer)
      start()
      finish()
    }
  }, [router])
  return path
}

export function TabLoading({ path }: { path: string }) {
  const tab = tabs.find((item) => item.to === path)
  return (
    <div role="status" data-tab-loading={tab?.id}>
      <span className="sr-only">Loading {tab?.label ?? 'page'}…</span>
      {tab?.id === 'home' ? <div className={s.hero} aria-hidden /> : (
        <div className="page" aria-hidden>
          <div className={s.heading} />
          <div className={s.controls} />
          {tab?.id === 'live' ? <ChannelPlaceholders guide /> :
            tab?.id === 'search' ? (
              <div className={s.genres}>
                {Array.from({ length: 10 }, (_, i) => <div key={i} />)}
              </div>
            ) : tab?.id === 'library' ? (
              <div className={s.stills}>
                {Array.from({ length: 4 }, (_, i) => <div key={i} className={s.poster} />)}
              </div>
            ) : <PosterPlaceholders />}
        </div>
      )}
    </div>
  )
}

export function PosterPlaceholders() {
  return (
    <div className={s.posters} aria-hidden>
      {Array.from({ length: 12 }, (_, i) => <div key={i} className={s.poster} />)}
    </div>
  )
}

export function ChannelPlaceholders({ guide = false }: { guide?: boolean }) {
  return (
    <div className={s.channels} data-guide={guide || undefined} aria-hidden>
      {Array.from({ length: 12 }, (_, i) => <div key={i} className={s.channel} />)}
    </div>
  )
}
