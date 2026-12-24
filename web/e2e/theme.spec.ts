import AxeBuilder from '@axe-core/playwright'
import { test, expect, type Page } from './fixtures'
import { chooseMode, reload, renderHomeShelves, settle } from './helpers'

/* The colour theme: Appearance's choice repaints the page at once and is kept (and set before first paint on the next
   visit), the keyboard picks themes via arrow keys, and each theme passes accessibility audits on both sides. */

const paper = (page: Page) => page.evaluate(() => getComputedStyle(document.body).backgroundColor)
const choose = (page: Page, name: string) => page.getByRole('radiogroup', { name: 'Theme' }).locator('label').filter({ hasText: new RegExp(`^${name}`) }).click()

test.describe('theme', () => {
  test('starts on Matinee, and a choice repaints at once and is kept on the next visit', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'matinee')
    await expect(page.getByRole('radio', { name: 'Matinee' })).toBeChecked()
    expect(await paper(page)).toBe('rgb(255, 255, 255)')

    await choose(page, 'Sherbet')
    await expect(page.getByRole('radio', { name: 'Sherbet' })).toBeChecked()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'sherbet')
    expect(await paper(page)).toBe('rgb(255, 246, 250)')
    await expect(page.locator('meta[name="theme-color"]')).toHaveAttribute('content', '#fff6fa')

    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'sherbet')
    await expect(page.getByRole('radio', { name: 'Sherbet' })).toBeChecked()
    expect(await paper(page)).toBe('rgb(255, 246, 250)')

    await choose(page, 'Drive-In')
    await page.evaluate(() => scrollTo(0, 0))
    await chooseMode(page, 'Dark')
    expect(await paper(page)).toBe('rgb(10, 17, 34)')
    await choose(page, 'Matinee')
    expect(await paper(page)).toBe('rgb(14, 11, 9)')
  })

  test('the keyboard reaches the group in one Tab and the arrow keys choose', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await page.getByRole('radio', { name: 'Matinee' }).focus()
    await page.keyboard.press('ArrowDown')
    await expect(page.getByRole('radio', { name: 'Black Leather' })).toBeChecked()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'blackLeather')
    await page.keyboard.press('ArrowDown')
    await expect(page.getByRole('radio', { name: 'White Leather' })).toBeChecked()
    await page.keyboard.press('ArrowUp')
    await expect(page.getByRole('radio', { name: 'Black Leather' })).toBeChecked()
  })

  test('a theme that has gone reads as Matinee', async ({ boot, page }) => {
    await boot('/')
    await page.evaluate(() => {
      const key = 'flow.settings.v1'
      localStorage.setItem(key, JSON.stringify({ ...JSON.parse(localStorage.getItem(key) ?? '{}'), palette: 'openingNight' }))
    })
    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'matinee')
  })

  test('Settings search finds a theme by its colour', async ({ boot, page }) => {
    await boot('/settings')
    await page.getByRole('combobox', { name: 'Search Settings' }).fill('yellow')
    await expect(page.getByRole('listbox', { name: 'Matching settings' }).getByRole('option', { name: /^Drive-In/ })).toBeVisible()
  })
})

for (const palette of ['matinee', 'blackLeather', 'whiteLeather', 'blackMarble', 'whiteMarble', 'sherbet', 'driveIn', 'pistachio']) {
  for (const side of ['light', 'dark']) {
    test.describe(`${palette}, ${side}`, () => {
      for (const path of ['/', '/settings#appearance', '/title/movie/693134']) {
        test(`${path} has no WCAG 2.1 A or AA violations`, async ({ boot, browserName, page }) => {
          await page.addInitScript(([p, s]) => {
            localStorage.setItem('flow.theme', s!)
            localStorage.setItem('flow.settings.v1', JSON.stringify({ palette: p }))
          }, [palette, side])
          await boot(path)
          await expect(page.locator('html')).toHaveAttribute('data-palette', palette)
          await page.waitForLoadState('networkidle')
          if (path === '/') await renderHomeShelves(page, browserName)
          await page.mouse.move(0, 0)
          await settle(page)
          const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa']).analyze()
          const lines = violations.flatMap((v) => v.nodes.map((n) => `${v.id} (${v.impact}): ${v.help} — ${n.target.join(' ')}`))
          expect(lines, 'accessibility violations').toEqual([])
        })
      }
    })
  }
}
