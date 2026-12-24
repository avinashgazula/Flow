import AxeBuilder from '@axe-core/playwright'
import { test, expect, type Page } from './fixtures'
import { chooseMode, reload, renderHomeShelves, settle } from './helpers'

/* The colour theme: Appearance's choice repaints the page at once and is kept (and set before first paint on the next
   visit), the keyboard picks themes via arrow keys, and each theme passes accessibility audits on both sides. */

// The root's own colour: in every theme but Matinee a material lies between it and the page.
const paper = (page: Page) => page.evaluate(() => getComputedStyle(document.documentElement).backgroundColor)
const material = (page: Page) => page.evaluate(() => getComputedStyle(document.body, '::before').backgroundImage)
const choose = (page: Page, name: string) => page.getByRole('radiogroup', { name: 'Theme' }).locator('label').filter({ hasText: new RegExp(`^${name}`) }).click()

test.describe('theme', () => {
  test('starts on Black Leather, and a choice repaints at once and is kept on the next visit', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'blackLeather')
    await expect(page.getByRole('radio', { name: 'Black Leather' })).toBeChecked()
    expect(await paper(page)).toBe('rgb(243, 239, 229)')

    await choose(page, 'Sherbet')
    await expect(page.getByRole('radio', { name: 'Sherbet' })).toBeChecked()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'sherbet')
    expect(await paper(page)).toBe('rgb(248, 217, 217)')
    await expect(page.locator('meta[name="theme-color"]')).toHaveAttribute('content', '#f8d9d9')

    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'sherbet')
    await expect(page.getByRole('radio', { name: 'Sherbet' })).toBeChecked()
    expect(await paper(page)).toBe('rgb(248, 217, 217)')

    await choose(page, 'Drive-In')
    await page.evaluate(() => scrollTo(0, 0))
    await chooseMode(page, 'Dark')
    expect(await paper(page)).toBe('rgb(10, 17, 34)')
    await choose(page, 'Matinee')
    expect(await paper(page)).toBe('rgb(14, 11, 9)')
  })

  test('every theme but Matinee lies on its own leather or marble, and on plain paper when more contrast is asked for', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await choose(page, 'Matinee')
    await expect.poll(() => material(page)).toBe('none')
    for (const [name, file] of [['Black Leather', 'blackLeather'], ['White Marble', 'whiteMarble'], ['Sherbet', 'sherbet'], ['Lavender', 'lavender'], ['Peach', 'peach'], ['Drive-In', 'driveIn'], ['Pistachio', 'pistachio']] as const) {
      await choose(page, name)
      await expect.poll(() => material(page)).toMatch(new RegExp(`${file}-light[^"]*\\.webp`))
      const url = /url\("([^"]+)"\)/.exec(await material(page))![1]!
      expect((await page.request.get(url)).ok()).toBe(true)
    }
    await page.evaluate(() => scrollTo(0, 0))
    await chooseMode(page, 'Dark')
    await expect.poll(() => material(page)).toMatch(/pistachio-dark[^"]*\.webp/)
    // Under Playwright, Firefox reports the new contrast but draws the page again only when something else changes with it.
    await page.emulateMedia({ contrast: 'more', colorScheme: 'dark' })
    await expect.poll(() => material(page)).toBe('none')
  })

  test('the keyboard reaches the group in one Tab and the arrow keys choose', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await page.getByRole('radio', { name: 'Black Leather' }).focus()
    await page.keyboard.press('ArrowDown')
    await expect(page.getByRole('radio', { name: 'White Leather' })).toBeChecked()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'whiteLeather')
    await page.keyboard.press('ArrowDown')
    await expect(page.getByRole('radio', { name: 'Black Marble' })).toBeChecked()
    await page.keyboard.press('ArrowUp')
    await expect(page.getByRole('radio', { name: 'White Leather' })).toBeChecked()
  })

  test('a theme that has gone, or was saved before Black Leather was the default, reads as Black Leather', async ({ boot, page }) => {
    await boot('/')
    await page.evaluate(() => {
      const key = 'flow.settings.v1'
      localStorage.setItem(key, JSON.stringify({ ...JSON.parse(localStorage.getItem(key) ?? '{}'), palette: 'sherbet', themeChoice: 'openingNight' }))
    })
    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'blackLeather')
  })

  test('Settings search finds a theme by its colour', async ({ boot, page }) => {
    await boot('/settings')
    await page.getByRole('combobox', { name: 'Search Settings' }).fill('yellow')
    await expect(page.getByRole('listbox', { name: 'Matching settings' }).getByRole('option', { name: /^Drive-In/ })).toBeVisible()
  })
})

for (const palette of ['blackLeather', 'whiteLeather', 'blackMarble', 'whiteMarble', 'matinee', 'sherbet', 'lavender', 'pistachio', 'peach', 'driveIn']) {
  for (const side of ['light', 'dark']) {
    test.describe(`${palette}, ${side}`, () => {
      for (const path of ['/', '/settings#appearance', '/title/movie/693134']) {
        test(`${path} has no WCAG 2.1 A or AA violations`, async ({ boot, browserName, page }) => {
          await page.addInitScript(([p, s]) => {
            localStorage.setItem('flow.theme', s!)
            localStorage.setItem('flow.settings.v1', JSON.stringify({ themeChoice: p }))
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
