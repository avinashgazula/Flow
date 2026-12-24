import { test, expect } from './fixtures'

/* What Simkl said is kept in the browser's own storage, so opening Marquee again asks only whether anything is new. The unit
   tests cover what is read when something is; this is the one that needs a real browser. */

test('Simkl’s library is read once, and a later visit only asks whether anything is new', async ({ boot, page }) => {
  const asked: string[] = []
  await page.route('https://api.simkl.com/**', async (route) => {
    const headers = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' }
    if (route.request().method() === 'OPTIONS') return route.fulfill({ status: 204, headers })
    const path = new URL(route.request().url()).pathname
    if (route.request().method() === 'GET') asked.push(path)
    const said: Record<string, unknown> = {
      '/sync/activities': { all: '2026-10-01T00:00:00Z' },
      '/users/settings': { user: { name: 'alex' }, account: { id: 42 } },
      '/sync/all-items/movies': { movies: [{ status: 'plantowatch', movie: { title: 'The Matrix', ids: { simkl: 1, tmdb: 603 } } }] },
    }
    await route.fulfill({ json: said[path] ?? null, headers })
  })
  await page.addInitScript(() => {
    if (location.protocol === 'about:' || localStorage.getItem('flow.settings.v1')) return
    const simklAccount = { accessToken: 'token', refreshToken: null, expiresAt: null, redirectURI: null }
    localStorage.setItem('flow.settings.v1', JSON.stringify({ simklClientID: 'client', simklAccount, tracker: 'simkl', syncInterval: 0 }))
  })
  const synced = () => page.evaluate(() => (JSON.parse(localStorage.getItem('flow.tracking.v1') ?? '{}') as { services?: { simkl?: { username?: string; watchlistBaseline?: string[] } } }).services?.simkl)

  await boot('/settings')
  await expect.poll(async () => (await synced())?.username).toBe('alex')
  expect((await synced())?.watchlistBaseline).toContain('movie:603')
  expect(asked.filter((path) => path.startsWith('/sync/all-items'))).toEqual(['/sync/all-items/shows', '/sync/all-items/movies'])

  asked.length = 0
  await page.reload()
  await expect.poll(() => asked.length).toBeGreaterThan(0)
  await page.waitForLoadState('networkidle')
  expect(asked).toEqual(['/sync/activities'])
})
