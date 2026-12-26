import { test, expect, type Page } from '../fixtures'

/* How long the site keeps people waiting, on a processor four times slower than this machine's, with everything the network
   says already recorded. It times and never fails on a number: run it on two builds and compare.

       npm run build && E2E_SUITE=speed npx playwright test --trace off --workers 1 --project chromium-phone
       E2E_DIST=/another/checkout/web/dist E2E_SUITE=speed …      the same for another build

   `blocked` is the time the page couldn't answer a tap (the part of every task over 50 ms); `worst` the longest one. */

const rounds = Number(process.env.SPEED_ROUNDS ?? 5)
const results = new Map<string, number[]>()
const note = (name: string, value: number) => void results.set(name, [...(results.get(name) ?? []), value])

test.describe.configure({ mode: 'serial', timeout: 300_000 })

test.beforeEach(async ({ page }) => {
  await page.addInitScript(() => {
    const tasks: { at: number; ms: number }[] = []
    Object.assign(window, { tasks })
    new PerformanceObserver((list) => list.getEntries().forEach((e) => tasks.push({ at: e.startTime, ms: e.duration }))).observe({ type: 'longtask', buffered: true })
  })
  const devtools = await page.context().newCDPSession(page)
  await devtools.send('Emulation.setCPUThrottlingRate', { rate: 4 })
})

const now = (page: Page) => page.evaluate(() => performance.now())
async function tasks(page: Page, name: string, since: number) {
  await page.waitForTimeout(400)
  const long = await page.evaluate((from) => (window as unknown as { tasks: { at: number; ms: number }[] }).tasks.filter((t) => t.at >= from).map((t) => t.ms), since)
  note(`${name}, blocked`, long.reduce((sum, ms) => sum + ms - 50, 0))
  note(`${name}, worst`, Math.max(0, ...long))
}

test.describe('with the service worker', () => {
  // It is what keeps the site's files between visits; the tests' own stand-ins switch the browser's cache off.
  test.use({ workers: true })
  test('Home, cold and warm', async ({ boot, page }) => {
  const hero = page.getByRole('region', { name: 'Featured titles' })
  const devtools = await page.context().newCDPSession(page)
  // A phone on a fair mobile connection: 9 Mbit a second, 85 ms each way there and back.
  await devtools.send('Network.enable')
  await devtools.send('Network.emulateNetworkConditions', { offline: false, latency: 170, downloadThroughput: 1_125_000, uploadThroughput: 200_000 })
  for (let i = 0; i < rounds; i++) {
    // The first visit is a cold one; the others come back to what it left.
    let start = Date.now()
    await boot('/')
    await expect(hero.getByRole('status')).toHaveText(/Title 1 of/)
    if (i === 0) note('Home cold, featured title', Date.now() - start)
    // A second visit, with the files and the answers of the first kept.
    await page.waitForTimeout(2000)
    start = Date.now()
    await page.reload({ waitUntil: 'commit' })
    await expect(hero.getByRole('status')).toHaveText(/Title 1 of/)
    note('Home warm, featured title', Date.now() - start)
    await page.waitForLoadState('networkidle')
    await tasks(page, 'Home warm', 0)
    const from = await now(page)
    for (let y = 0; y < 14; y++) {
      await page.evaluate(() => window.scrollBy({ top: 300, behavior: 'instant' }))
      await page.waitForTimeout(60)
    }
    await tasks(page, 'Home scrolled', from)
  }
})
})

test('a title from Home and back', async ({ boot, page }) => {
  await boot('/')
  await page.waitForLoadState('networkidle')
  // Titles the recordings hold every answer for.
  const known = ['movie/693134', 'show/1396', 'movie/157336', 'movie/872585']
  const there: string[] = []
  for (const id of known) if (await page.locator(`main a[href^="/title/${id}"]`).count()) there.push(id)
  expect(there.length).toBeGreaterThan(0)
  for (let i = 0; i < rounds; i++) {
    const link = page.locator(`main a[href^="/title/${there[i % there.length]}"]`).first()
    await link.scrollIntoViewIfNeeded()
    await page.waitForTimeout(500)
    const start = await now(page)
    await link.dispatchEvent('click', { button: 0 })
    await expect(page.getByRole('button', { name: /^(Play|Resume)/ }).first()).toBeVisible()
    note('Title opened, Play is there', (await now(page)) - start)
    await page.waitForLoadState('networkidle')
    await tasks(page, 'Title opened', start)
    const back = await now(page)
    await page.goBack()
    await expect(link).toBeVisible()
    note('Back on Home', (await now(page)) - back)
    await tasks(page, 'Back on Home', back)
  }
})

test('Explore and Library', async ({ boot, page }) => {
  await boot('/')
  await page.waitForLoadState('networkidle')
  for (let i = 0; i < rounds; i++) {
    for (const name of ['Explore', 'Library', 'Home']) {
      const start = await now(page)
      await page.getByRole('link', { name, exact: true }).first().dispatchEvent('click', { button: 0 })
      await expect(page).toHaveURL(name === 'Home' ? /\/$/ : new RegExp(name.toLowerCase()))
      await page.waitForTimeout(700)
      await tasks(page, `${name} opened`, start)
    }
  }
})

test.afterAll(() => {
  const rows = [...results].map(([name, all]) => {
    const sorted = [...all].sort((a, b) => a - b)
    const middle = sorted.length % 2 ? sorted[(sorted.length - 1) / 2]! : (sorted[sorted.length / 2 - 1]! + sorted[sorted.length / 2]!) / 2
    return `| ${name} | ${Math.round(middle)} (${Math.round(sorted[0]!)}–${Math.round(sorted.at(-1)!)}) | ${sorted.length} |`
  })
  if (rows.length) console.log(['| Milliseconds, median (lowest–highest) | | n |', '|---|---|---|', ...rows].join('\n'))
  results.clear()
})
