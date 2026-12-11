import { lazy, Suspense } from 'react'
import { useRouterState } from '@tanstack/react-router'
import { useOnline, useUpdateReady } from '../lib/pwa/update'

const NoticeStack = lazy(() => import('./NoticeStack'))

/** Two quiet notes about the app itself: offline and update-ready. Neither loads on a normal first visit. */
export function Notices() {
  const online = useOnline()
  const updateReady = useUpdateReady()
  const watching = useRouterState({ select: (r) => r.location.pathname.startsWith('/watch') })
  if (watching || (online && !updateReady)) return null
  return (
    <Suspense fallback={null}>
      <NoticeStack online={online} updateReady={updateReady} />
    </Suspense>
  )
}
