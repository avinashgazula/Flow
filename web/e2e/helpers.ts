import { expect, type Page } from '@playwright/test'

export interface VideoState {
  time: number
  paused: boolean
  duration: number
  rate: number
  ready: number
}

/** What the page's one <video> is doing, read straight from the element. */
export const videoState = (page: Page) =>
  page.evaluate<VideoState | null>(() => {
    const v = document.querySelector('video')
    return v ? { time: v.currentTime, paused: v.paused, duration: v.duration, rate: v.playbackRate, ready: v.readyState } : null
  })

/** Waits until the picture has begun and its clock is running forward: two readings, a moment apart, that differ. */
export async function expectPlaying(page: Page) {
  await expect.poll(async () => (await videoState(page))?.ready ?? 0, { message: 'the video has data to show', timeout: 20_000 }).toBeGreaterThanOrEqual(3)
  const before = (await videoState(page))!.time
  await expect.poll(async () => (await videoState(page))!.time, { message: 'the video’s clock advances', timeout: 15_000 }).toBeGreaterThan(before + 0.3)
  expect((await videoState(page))!.paused).toBe(false)
}

/** The player's controls fade after a moment. A mouse brings them back by moving; a finger by tapping the picture. */
export async function wake(page: Page) {
  const idle = page.locator('[data-idle]')
  const { width, height } = page.viewportSize()!
  if (await page.evaluate(() => matchMedia('(pointer: coarse)').matches)) {
    if ((await idle.count()) === 0) return
    await page.touchscreen.tap(width / 2, height / 2)
  } else {
    // Controls that are still visible may be about to time out. Moving also resets their timer.
    await page.mouse.move(width / 2, height / 2)
    await page.mouse.move(width / 2 + 12, height / 2 + 12)
  }
  await expect(idle).toHaveCount(0)
}

/** Opens a path in the player and plays the first source in the picker, which the sample data puts at the top. */
export async function playFirstSource(page: Page) {
  await page.getByRole('option', { name: /1080p.*WEB-DL/ }).click()
  await expectPlaying(page)
  // The connecting screen fades out once the picture runs, and has a Close Player of its own until it has gone.
  await expect(page.locator('[data-leaving]').filter({ has: page.getByRole('button', { name: 'Close Player', exact: true }) })).toHaveCount(0)
}

/** The player's panel buttons are in the controls bar. A phone shows them behind the same names. */
export const control = (page: Page, name: string | RegExp) => page.getByRole('button', { name, exact: typeof name === 'string' })

/** WebKit stalls when axe or repeated focus screenshots force layout of
 * deferred Home shelves. Render all shelves for these two full-page checks. */
export async function renderHomeShelves(page: Page, browserName: string) {
  if (browserName === 'webkit') await page.addStyleTag({ content: 'main section { content-visibility: visible !important; }' })
}

/** Lets everything that is fading or sliding finish (a loop would never), so what is read or photographed is the resting page.
 * A shelf below the screen isn't drawn, and Chromium stops its loading pulse there for good, so that isn't waited for. */
export const settle = (page: Page) =>
  page.evaluate(
    () =>
      new Promise<void>((resolve) =>
        requestAnimationFrame(() =>
          requestAnimationFrame(() => void Promise.all(document.getAnimations().filter((a) => a.effect?.getComputedTiming().iterations !== Infinity && (a as CSSAnimation).animationName !== 'loading-pulse').map((a) => a.finished.catch(() => undefined))).then(() => resolve())),
        ),
      ),
  )

/* A page that is still finishing its own navigation (a redirect, the router tidying the address) makes Firefox and WebKit
   abort or interrupt the next goto or reload: let it go quiet first. */
export async function go(page: Page, url: string) {
  await page.waitForLoadState('networkidle')
  // WebKit reports the app's router finishing the last in-page navigation (a click, a search) as a navigation that
  // interrupts this one, on a busy machine even after the network is idle. The page did arrive; ask for the address again.
  for (let attempt = 0; ; attempt++) {
    try {
      await page.goto(url, { waitUntil: 'domcontentloaded' })
      return
    } catch (error) {
      if (attempt >= 2 || !/interrupted by another navigation/.test(String(error))) throw error
    }
  }
}
export async function reload(page: Page) {
  await page.waitForLoadState('networkidle')
  await page.reload({ waitUntil: 'domcontentloaded' })
}

/** Opens the source picker from a title page: the More button's menu has it (Play opens it too when Settings says to choose).
 *  A menu closes when the page scrolls, as any menu does, and a page still settling (the reviews arriving under the fold) can
 *  nudge the scroll once, so opening is retried until the menu stays. */
export async function openSources(page: Page) {
  const more = page.getByRole('button', { name: 'More', exact: true })
  await expect(async () => {
    await more.evaluate((el) => el.scrollIntoView({ block: 'center', behavior: 'instant' }))
    if ((await more.getAttribute('aria-expanded')) !== 'true') await more.click()
    await page.getByRole('menuitem', { name: 'Choose Source' }).click({ timeout: 1500 })
  }).toPass({ timeout: 20_000 })
}

/** Light or dark, chosen where it lives: Settings, Appearance. */
export async function chooseMode(page: Page, mode: 'Light' | 'Dark') {
  await page.getByRole('combobox', { name: 'Light or Dark' }).click()
  await page.getByRole('listbox', { name: 'Light or Dark' }).getByRole('option', { name: mode }).click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', mode.toLowerCase())
}
