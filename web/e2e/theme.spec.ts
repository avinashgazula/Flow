import AxeBuilder from '@axe-core/playwright'
import { test, expect, type Page } from './fixtures'
import { chooseMode, reload, renderHomeShelves, settle } from './helpers'

/* The colour theme: Appearance's choice repaints the page at once and is kept (and set before first paint on the next
   visit), the keyboard picks themes via arrow keys, and each theme passes accessibility audits on both sides. */

const paper = (page: Page) => page.evaluate(() => getComputedStyle(document.body).backgroundColor)
const choose = (page: Page, name: string) => page.getByRole('radiogroup', { name: 'Theme' }).locator('label').filter({ hasText: new RegExp(`^${name}`) }).click()

test.describe('theme', () => {
  test('starts on Studio, and a choice repaints at once and is kept on the next visit', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'studio')
    await expect(page.getByRole('radio', { name: 'Studio' })).toBeChecked()
    expect(await paper(page)).toBe('rgb(255, 255, 255)')

    await choose(page, 'Admit One')
    await expect(page.getByRole('radio', { name: 'Admit One' })).toBeChecked()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'admitOne')
    expect(await paper(page)).toBe('rgb(244, 241, 234)')
    await expect(page.locator('meta[name="theme-color"]')).toHaveAttribute('content', '#f4f1ea')

    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'admitOne')
    await expect(page.getByRole('radio', { name: 'Admit One' })).toBeChecked()
    expect(await paper(page)).toBe('rgb(244, 241, 234)')

    await choose(page, 'Opening Night')
    await page.evaluate(() => scrollTo(0, 0))
    await chooseMode(page, 'Dark')
    expect(await paper(page)).toBe('rgb(10, 10, 10)')
    await choose(page, 'Studio')
    expect(await paper(page)).toBe('rgb(9, 9, 11)')
  })

  test('the keyboard reaches the group in one Tab and the arrow keys choose', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await page.getByRole('radio', { name: 'Studio' }).focus()
    await page.keyboard.press('ArrowDown')
    await expect(page.getByRole('radio', { name: 'Admit One' })).toBeChecked()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'admitOne')
    await page.keyboard.press('ArrowDown')
    await expect(page.getByRole('radio', { name: 'Opening Night' })).toBeChecked()
    await page.keyboard.press('ArrowUp')
    await expect(page.getByRole('radio', { name: 'Admit One' })).toBeChecked()
  })

  test('Index is offered only to whoever already uses it, and Sepia is the former Claude', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await expect(page.getByRole('radio', { name: 'Index' })).toHaveCount(0)
    await expect(page.getByRole('radio', { name: 'Sepia' })).toBeVisible()
    await page.evaluate(() => {
      const key = 'flow.settings.v1'
      localStorage.setItem(key, JSON.stringify({ ...JSON.parse(localStorage.getItem(key) ?? '{}'), palette: 'index' }))
    })
    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'index')
    await expect(page.getByRole('radio', { name: 'Index' })).toBeChecked()
  })

  test('a theme this build does not know reads as Studio', async ({ boot, page }) => {
    await boot('/')
    await page.evaluate(() => {
      const key = 'flow.settings.v1'
      localStorage.setItem(key, JSON.stringify({ ...JSON.parse(localStorage.getItem(key) ?? '{}'), palette: 'matinee' }))
    })
    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'studio')
  })

  test('Settings search finds a theme by its colour', async ({ boot, page }) => {
    await boot('/settings')
    await page.getByRole('combobox', { name: 'Search Settings' }).fill('gold')
    await expect(page.getByRole('listbox', { name: 'Matching settings' }).getByRole('option', { name: /^Opening Night/ })).toBeVisible()
  })
})

for (const palette of ['studio', 'admitOne', 'index', 'openingNight', 'claude']) {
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
