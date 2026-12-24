import { test as base, expect, type Page } from '@playwright/test'
import { answer, isRecorded, recordedAt } from './recordings'
import { serve } from './services'
import { visitor } from './visitor'

/* The browser tests run against the production build in the browser of someone who has used it for a while (visitor.ts).
   TMDB and TheSportsDB answer from recordings of what they really said (recordings.ts), and the viewer's own services are
   small ones of the tests' (services.ts). Nothing leaves the machine: a request to anywhere else
   fails the test, so a change that starts calling out to somewhere new can't slip through. Every test also fails on a
   console error, a page error, an unhandled rejection or a failed request to the site itself, whatever it was checking. */

/** A 2x3 grey PNG. TMDB's artwork is hundreds of image addresses; one picture stands in for all. */
const picture = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAIAAAA2iEnWAAAADklEQVR4nGMoBwMGFAoAV/AIX0R9c8gAAAAASUVORK5CYII=', 'base64')

export interface Report {
  console: string[]
  pageErrors: string[]
  failedRequests: string[]
  /** Requests that left the preview server with no stand-in. */
  unstubbed: string[]
}

/** Test-specific things a spec may ask for. */
export interface Options {
  /** Allow console errors whose text matches (an error a test provokes on purpose). */
  expectedConsoleErrors: RegExp | null
  /** Allow failed requests to the site itself whose "METHOD url reason" text matches (a test that cuts the network). */
  expectedFailedRequests: RegExp | null
  /** Let the site's service worker run (only the offline spec wants it). */
  workers: boolean
}

export const test = base.extend<{ report: Report; boot: (path: string) => Promise<void> } & Options>({
  expectedConsoleErrors: [null, { option: true }],
  expectedFailedRequests: [null, { option: true }],
  workers: [false, { option: true }],
  serviceWorkers: async ({ workers }, use) => use(workers ? 'allow' : 'block'),

  report: [
    async ({ page, context, baseURL, expectedConsoleErrors, expectedFailedRequests }, use) => {
      const origin = new URL(baseURL!).origin
      const report: Report = { console: [], pageErrors: [], failedRequests: [], unstubbed: [] }
      const guesses: { asked: string; page: string }[] = []
      const opened = new Set<string>()
      page.on('framenavigated', (frame) => opened.add(new URL(frame.url()).pathname))

      // The recordings were made at one moment (what is on tonight, how long ago). Pinning the clock to it keeps every run
      // the same; it still moves forward, so timers and the player's clock behave.
      await page.clock.setFixedTime(new Date(recordedAt))

      // The stand-ins. A route added later by a spec wins over these, so one test can answer a request its own way.
      await context.route(
        (url) => url.origin !== origin && url.protocol.startsWith('http'),
        async (route) => {
          const url = new URL(route.request().url())
          if (url.hostname === 'image.tmdb.org') return route.fulfill({ status: 200, body: picture, headers: { 'content-type': 'image/png', 'access-control-allow-origin': '*' } })
          if (isRecorded(url)) {
            const recorded = await answer(url)
            if (recorded) return route.fulfill({ status: recorded.status, json: recorded.body, headers: { 'access-control-allow-origin': '*' } })
          }
          if (await serve(route, url)) return
          url.searchParams.delete('api_key')
          const asked = `${route.request().method()} ${url.origin}${url.pathname}${url.search}`
          // The site loads a title or a person ahead when the pointer or the keyboard comes to rest on them, and who that is
          // after a page changes is chance. Such a guess is left unanswered, and only counts if their page was then opened.
          const guess = isRecorded(url) && /^\/3\/(movie|tv|person)\/(\d+)(\/reviews)?$/.exec(url.pathname)
          if (guess) return void guesses.push({ asked, page: guess[1] === 'person' ? `/person/${guess[2]}` : `/title/${guess[1] === 'tv' ? 'show' : guess[1]}/${guess[2]}` })
          report.unstubbed.push(asked)
          return route.abort('blockedbyclient')
        },
      )

      // A page that is left while it is still loading has its requests cut off, and WebKit and Firefox report that as a
      // failure ("internal error", NS_BINDING_ABORTED) where Chromium says it was cancelled. Anything within a moment of
      // a navigation starting is that, not the site failing.
      let navigating = 0
      const leaving = () => Date.now() - navigating < 3000
      const cutOff = /internal error|NS_BINDING_ABORTED|NS_ERROR_ABORT|cancel/i
      page.on('request', (request) => {
        if (request.isNavigationRequest()) navigating = Date.now()
      })
      page.on('framenavigated', () => (navigating = Date.now()))

      // Errors only: browsers add warnings of their own about the page (WebKit on preload hints, for one) that are theirs to judge.
      page.on('console', (message) => {
        if (message.type() !== 'error') return
        const text = message.text()
        if (expectedConsoleErrors?.test(text)) return
        // Safari's engine on a Mac says this of its own media buttons, which Playwright's build ships without pictures for.
        if (/^Button failed to load, iconName = [\w-]+, layoutTraits = \[MacOSLayoutTraits/.test(text)) return
        // index.html warms up its connections to TMDB. No route can stand in for a preconnect, so this one thing meets the
        // test machine's real network, and WebKit reports how that went. The requests themselves are still answered here.
        if (/^Failed to preconnect to https:\/\/(image\.tmdb\.org|api\.themoviedb\.org)\//.test(text)) return
        if (leaving() && /Failed to load resource/.test(text) && cutOff.test(text)) return
        report.console.push(`${message.type()}: ${text}`)
      })
      page.on('pageerror', (error) => report.pageErrors.push(error.message))
      // A promise nobody handled is reported by the page, not thrown into the test: relay it from inside.
      await context.exposeBinding('__e2eRejection', (_source, text: string) => void report.pageErrors.push(`unhandled rejection: ${text}`))
      await context.addInitScript(() => {
        window.addEventListener('unhandledrejection', (event) => {
          const reason = event.reason as { stack?: string; message?: string } | undefined
          void (window as unknown as { __e2eRejection: (t: string) => void }).__e2eRejection(String(reason?.stack ?? reason?.message ?? reason))
        })
      })
      page.on('requestfailed', (request) => {
        if (new URL(request.url()).origin !== origin) return
        const why = request.failure()?.errorText ?? ''
        // A request the page itself gave up on (it left the page, or the player seeked past it) isn't a failure.
        if (/abort|cancel/i.test(why)) return
        if (leaving() && cutOff.test(why)) return
        const line = `${request.method()} ${request.url()} ${why}`
        if (!expectedFailedRequests?.test(line)) report.failedRequests.push(line)
      })
      page.on('response', (response) => {
        if (new URL(response.url()).origin === origin && response.status() >= 400) report.failedRequests.push(`${response.status()} ${response.request().method()} ${response.url()}`)
      })

      await use(report)

      // After the test body: whatever the page did on its own while the test was looking elsewhere counts too.
      report.unstubbed.push(...guesses.filter((g) => [...opened].some((path) => path === g.page || path.startsWith(`${g.page}/`))).map((g) => g.asked))
      expect.soft(report.unstubbed, 'requests that left the site with no stand-in').toEqual([])
      expect.soft(report.pageErrors, 'page errors and unhandled rejections').toEqual([])
      expect.soft(report.console, 'console errors').toEqual([])
      expect.soft(report.failedRequests, 'failed requests to the site itself').toEqual([])
    },
    { auto: true },
  ],

  /** Opens a path of the site in the visitor's browser and waits until the app has drawn its page. */
  boot: async ({ page }, use) => {
    const held = await visitor()
    let moved = false
    await use(async (path) => {
      // Once: what a test changes has to be there after a reload.
      if (!moved) {
        await page.addInitScript((items) => {
          if (location.protocol === 'about:') return
          // A test may have written settings of its own first, on every load: they are laid over the visitor's.
          const settings = JSON.parse(localStorage.getItem('flow.settings.v1') ?? '{}')
          if (settings.tmdbKey !== undefined) return
          for (const [key, value] of Object.entries(items)) {
            if (key === 'flow.settings.v1') localStorage.setItem(key, JSON.stringify({ ...(value as object), ...settings }))
            else if (localStorage.getItem(key) === null) localStorage.setItem(key, JSON.stringify(value))
          }
        }, held)
        moved = true
      }
      await page.goto(path)
      await page.locator('#root > *').first().waitFor({ state: 'attached' })
    })
  },
})

export { expect }
export type { Page }
