import { test, expect, type Page } from './fixtures'
import { go, reload } from './helpers'
import { routes } from './sitemap'

/* The typeface: one face for titles, reading text and controls alike. Default is San Francisco on Apple devices and Mona
   Sans elsewhere; Appearance's choice sets all of it at once and is kept, only the chosen web font is downloaded, and every
   page's title is no bigger than the display scale. */

const family = (page: Page, selector: string) => page.locator(selector).first().evaluate((el) => getComputedStyle(el).fontFamily)
const bodyFace = (page: Page) => page.evaluate(() => getComputedStyle(document.body).fontFamily)

const choose = (page: Page, name: string) =>
  page
    .getByRole('radiogroup', { name: 'Typeface' })
    .locator('label')
    .filter({ hasText: new RegExp(`^${name}`) })
    .click()

test.describe('typeface', () => {
  test('starts on Default, and a choice sets the body text at once and is kept on the next visit', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await expect(page.locator('html')).toHaveAttribute('data-font', 'system')
    // San Francisco where the device has it, then Mona Sans.
    expect(await bodyFace(page)).toMatch(/-apple-system.*Mona Sans Variable/)
    await expect(page.getByRole('radio', { name: 'Default' })).toBeChecked()

    await choose(page, 'Inter')
    await expect(page.getByRole('radio', { name: 'Inter' })).toBeChecked()
    await expect(page.locator('html')).toHaveAttribute('data-font', 'inter')
    expect(await bodyFace(page)).toContain('Inter Variable')
    // The browser has the face by the time the next frame is drawn: the text on the page really is set in it.
    await expect.poll(() => page.evaluate(() => document.fonts.check('600 15px "Inter Variable"'))).toBe(true)

    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-font', 'inter')
    await expect(page.getByRole('radio', { name: 'Inter' })).toBeChecked()
    expect(await bodyFace(page)).toContain('Inter Variable')

    await choose(page, 'Mono')
    expect(await bodyFace(page)).toContain('Monaspace Neon')
    await reload(page)
    expect(await bodyFace(page)).toContain('Monaspace Neon')
  })

  test('the keyboard reaches the group in one Tab and the arrow keys choose', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await page.getByRole('radio', { name: 'Default' }).focus()
    await page.keyboard.press('ArrowDown')
    await expect(page.getByRole('radio', { name: 'Inter' })).toBeChecked()
    await expect(page.locator('html')).toHaveAttribute('data-font', 'inter')
    await page.keyboard.press('ArrowDown')
    await expect(page.getByRole('radio', { name: 'Geist' })).toBeChecked()
    await page.keyboard.press('ArrowUp')
    await expect(page.getByRole('radio', { name: 'Inter' })).toBeChecked()
  })

  test('a typeface an older build saved as Ioskeley reads as Mono', async ({ boot, page }) => {
    await boot('/')
    await page.evaluate(() => {
      const key = 'flow.settings.v1'
      localStorage.setItem(key, JSON.stringify({ ...JSON.parse(localStorage.getItem(key) ?? '{}'), font: 'ioskeley' }))
    })
    await go(page, '/settings#appearance')
    await expect(page.locator('html')).toHaveAttribute('data-font', 'mono')
    await expect(page.getByRole('radio', { name: 'Mono' })).toBeChecked()
  })

  test('the titles and the controls both follow the choice', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await choose(page, 'Geist')
    await go(page, '/')
    await expect(page.getByRole('heading', { name: 'Continue Watching' })).toBeVisible()
    expect(await bodyFace(page)).toContain('Geist Variable')
    // One face: the section title, the navigation and the buttons are all set in the choice.
    expect(await family(page, 'h2:has-text("Continue Watching")')).toContain('Geist Variable')
    expect(await page.getByRole('link', { name: 'Explore', exact: true }).first().evaluate((el) => getComputedStyle(el).fontFamily)).toContain('Geist Variable')
    expect(await page.getByRole('link', { name: /^Resume/ }).first().evaluate((el) => getComputedStyle(el).fontFamily)).toContain('Geist Variable')
  })

  test('only the face that is chosen is downloaded, and Default downloads none of the others', async ({ boot, page }) => {
    const files: string[] = []
    page.on('request', (r) => {
      if (/(inter|geist|manrope)-[\w-]*wght-normal.*\.woff2/.test(r.url())) files.push(r.url())
    })
    await boot('/library')
    await expect(page.getByRole('heading', { name: 'Library', level: 1 })).toBeVisible()
    await page.evaluate(() => document.fonts.ready)
    expect(files).toEqual([])
    await go(page, '/settings#appearance')
    await choose(page, 'Manrope')
    await expect.poll(() => files.length).toBeGreaterThan(0)
    await go(page, '/library')
    await expect(page.getByRole('heading', { name: 'Library', level: 1 })).toBeVisible()
    expect(await bodyFace(page)).toContain('Manrope Variable')
  })
})

test.describe('page titles', () => {
  test('are no bigger than the display scale, and neither is Home’s lead, set on its plate', async ({ boot, page }) => {
    await boot('/')
    await expect(page.getByRole('heading', { name: 'Continue Watching' })).toBeVisible()
    // The lead's name as words: it sits on a paper plate over the picture, so it is set no bigger than the display scale
    // (--fs-display), and a page's title is smaller still (--fs-page-title). A slide swaps its words for the title's logo
    // once the logo arrives, so the size is read from a probe with the name's own class and only words in it.
    await expect(page.locator('[class*="_lead_"] [class*="_name_"]').first()).toBeAttached()
    const lead = await page.evaluate(() => {
      const name = document.querySelector('[class*="_lead_"] [class*="_name_"]')
      if (!name?.parentElement) return { size: 0, display: 0 }
      const probe = document.createElement(name.tagName)
      probe.className = name.className
      probe.textContent = 'Dune'
      name.parentElement.appendChild(probe)
      const size = parseFloat(getComputedStyle(probe).fontSize)
      probe.style.font = '400 var(--fs-display) / 1 sans-serif'
      const display = parseFloat(getComputedStyle(probe).fontSize)
      probe.remove()
      return { size, display }
    })
    expect(lead.size).toBeGreaterThan(30)
    expect(lead.size, `the lead (${lead.size}px) against the display scale (${lead.display}px)`).toBeLessThanOrEqual(lead.display + 0.5)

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
      expect(px, `${r.name}: the page title (${px}px) against the display scale (${display}px)`).toBeLessThanOrEqual(display + 0.5)
      // Every title is in the one face, a film's name where its logo would be included.
      expect(await h1.evaluate((el) => getComputedStyle(el).fontFamily), r.name).toContain('Mona Sans Variable')
      if (r.name !== 'A film') {
        const title = await h1.evaluate((el) => {
          const probe = document.createElement('div')
          probe.style.fontSize = 'var(--fs-page-title)'
          el.appendChild(probe)
          const size = parseFloat(getComputedStyle(probe).fontSize)
          probe.remove()
          return size
        })
        expect(px, `${r.name}: the page title against --fs-page-title`).toBeLessThanOrEqual(title + 0.5)
      }
    }
  })
})
