import { test, expect, type Page } from './fixtures'
import { go } from './helpers'
import { routes } from './sitemap'

/* Single default typeface: Inter Variable for interface, body, and titles, with zero font picker options in Settings. */

const bodyFace = (page: Page) => page.evaluate(() => getComputedStyle(document.body).fontFamily)

test.describe('typeface', () => {
  test('uses Inter Variable everywhere and removes typeface picker options from Settings', async ({ boot, page }) => {
    await boot('/settings#appearance')
    expect(await bodyFace(page)).toMatch(/^"?Inter Variable"?,/)
    await expect.poll(() => page.evaluate(() => document.fonts.check('600 15px "Inter Variable"'))).toBe(true)
    await expect(page.getByRole('radiogroup', { name: 'Typeface' })).toHaveCount(0)
    await expect(page.getByRole('combobox', { name: 'Titles Typeface' })).toHaveCount(0)
  })
})

test.describe('page titles', () => {
  test('use the display scale and keep Inter on Home’s Cinema title', async ({ boot, page }) => {
    await boot('/')
    const lead = page.getByRole('region', { name: 'Featured titles' }).getByRole('heading', { level: 2 })
    await expect(lead).toBeVisible()
    const cinema = await lead.evaluate((el) => ({
      size: parseFloat(getComputedStyle(el).fontSize),
      face: getComputedStyle(el).fontFamily,
    }))
    expect(cinema.size).toBeGreaterThan(30)
    expect(cinema.size).toBeLessThanOrEqual(94)
    expect(cinema.face).toContain('Inter Variable')

    const places = [...routes.filter((r) => ['Explore', 'Search', 'Library', 'Live TV', 'Settings', 'A film', 'A person', 'A collection', 'An address the site doesn’t have'].includes(r.name)), { name: 'Upcoming', path: '/library?list=upcoming' }, { name: 'History', path: '/library?list=history' }, { name: 'Stats', path: '/library?list=stats' }, { name: 'Sports', path: '/library?list=sports' }]
    for (const r of places) {
      await go(page, `${r.path}${r.path.includes('?') ? '&' : '?'}demo`)
      const h1 = page.getByRole('heading', { level: 1 }).first()
      await expect(h1, r.name).toBeVisible()
      const px = await h1.evaluate((el) => parseFloat(getComputedStyle(el).fontSize))
      const display = await h1.evaluate((el) => {
        const probe = document.createElement('div')
        probe.style.fontSize = 'var(--fs-display)'
        el.appendChild(probe)
        const size = parseFloat(getComputedStyle(probe).fontSize)
        probe.remove()
        return size
      })
      const limit = r.name === 'A film' ? 94 : display
      expect(px, `${r.name}: the page title (${px}px) against its display scale (${limit}px)`).toBeLessThanOrEqual(limit + 0.5)
      expect(await h1.evaluate((el) => getComputedStyle(el).fontFamily), r.name).toContain('Inter Variable')
    }
  })
})
