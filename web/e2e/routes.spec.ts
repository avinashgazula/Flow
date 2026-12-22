import { expect, test } from './fixtures'
import { routes } from './sitemap'

/* Every address the site answers draws its real content, with the fixture's gate on console errors, page errors,
   unhandled rejections and failed requests to the site itself. */

for (const route of routes) {
  test(`${route.name} draws its content (${route.path})`, async ({ boot, page }) => {
    await boot(route.path)
    await route.ready(page)
  })
}

for (const [path, name] of [
  ['/explore', 'Explore'],
  ['/library?list=stats', 'Stats'],
  ['/settings#playback', 'Playback'],
  ['/collection/726871', 'Dune Collection'],
  ['/person/1190668', 'Timothée Chalamet'],
  ['/no-such-page', 'Not Found'],
  ['/title/movie/693134', 'Dune: Part Two'],
] as const) {
  test(`the browser tab is named ${name} (${path})`, async ({ boot, page }) => {
    await boot(path)
    await expect(page).toHaveTitle(`${name} – Marquee`)
  })
}

test('the browser tab gives the name back on the way Home', async ({ boot, page }) => {
  await boot('/explore')
  await expect(page).toHaveTitle('Explore – Marquee')
  await page.getByRole('link', { name: 'Marquee home' }).click()
  await expect(page.getByRole('heading', { name: 'Trending Movies' })).toBeVisible()
  await expect(page).toHaveTitle('Marquee')
})

/* The page's policy (scripts/csp.ts). Every other test here would fail on a script or a file it wrongly refuses. */
test.describe('a script that isn’t the site’s', () => {
  test.use({ expectedConsoleErrors: /Content.Security.Policy|Refused to (execute|load)|violates the following/i })
  test('doesn’t run', async ({ boot, page }) => {
    await boot('/explore')
    const ran = await page.evaluate(async () => {
      const mark = window as unknown as { intruder?: string }
      const written = document.createElement('script')
      written.textContent = 'window.intruder = "written into the page"'
      document.head.append(written)
      const holder = document.createElement('div')
      holder.innerHTML = '<img src="data:," onerror="window.intruder = \'an attribute\'">'
      document.body.append(holder)
      await new Promise((done) => setTimeout(done, 500))
      return mark.intruder ?? 'nothing'
    })
    expect(ran).toBe('nothing')
  })
})

/* A page a few pixels too wide drifts under the thumb while it is read. 320px is also a desktop window at 400% zoom. */
for (const path of [...routes.filter((r) => !/watch|continue/.test(r.path)).map((r) => r.path), '/library?list=stats', '/library?list=upcoming', '/library?list=sports', '/settings#appearance']) {
  test(`the page doesn’t scroll sideways on a phone (${path})`, async ({ boot, page }) => {
    await page.setViewportSize({ width: 390, height: 740 })
    await boot(path)
    await page.locator('h1').first().waitFor({ state: 'attached' })
    for (const width of [390, 320]) {
      await page.setViewportSize({ width, height: 740 })
      await expect.poll(() => page.evaluate(() => {
        window.scrollTo(99, 0)
        const moved = window.scrollX
        window.scrollTo(0, 0)
        return moved
      }), `${width}px wide`).toBe(0)
    }
  })
}
