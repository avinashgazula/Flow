import { test, expect, type Page } from './fixtures'
import { renderHomeShelves, settle } from './helpers'

/* Using the site without a pointer: the Tab key reaches every control, the focus is visible, the Go shortcuts and the
   shortcuts sheet work, and Escape closes what opened. (The player's own keys are in player.spec.ts.) */

/** Marks every control a keyboard should reach (visible, enabled, in the Tab order) and returns how many there are. */
// With macOS defaults, Option-Tab includes every link and control in WebKit's focus order.
const tabKey = (browserName: string) => browserName === 'webkit' && process.platform === 'darwin' ? 'Alt+Tab' : 'Tab'

async function markControls(page: Page) {
  return page.evaluate(() => {
    const selector = 'a[href], button, input, select, textarea, summary, [tabindex]'
    let n = 0
    for (const el of document.querySelectorAll<HTMLElement>(selector)) {
      const style = getComputedStyle(el)
      const box = el.getBoundingClientRect()
      const disabled = (el as HTMLButtonElement).disabled
      const inert = el.closest('[inert], [aria-hidden="true"], [hidden]')
      // A group of radios is one stop in the Tab order: Tab lands on the chosen one and the arrow keys move within the group
      // (typeface.spec.ts). The others are not meant to be reached by Tab.
      const otherRadio = el instanceof HTMLInputElement && el.type === 'radio' && !el.checked && !!document.querySelector(`input[type="radio"][name="${el.name}"]:checked`)
      if (el.tabIndex < 0 || disabled || otherRadio || inert || style.visibility === 'hidden' || style.display === 'none' || box.width === 0 || box.height === 0) continue
      el.dataset.e2eControl = String(n++)
    }
    return n
  })
}

/** Presses Tab until every marked control has had focus, or gives up; returns the ones never reached. */
async function tabThroughAll(page: Page, count: number, limit: number, key: string) {
  const seen = new Set<number>()
  // Start from the top of the page: Firefox carries on from the last focused control (the search field starts focused) otherwise.
  await page.evaluate(() => {
    ;(document.activeElement as HTMLElement | null)?.blur()
    document.body.tabIndex = -1
    document.body.focus()
    document.body.removeAttribute('tabindex')
  })
  // Rows can draw more cards after the controls were marked, and each is a Tab stop too: on a busy machine that can be
  // dozens, so the cap on presses also grows with what is on the page when the walk reaches it.
  const stops = () => page.evaluate(() => document.querySelectorAll('a[href], button, input, select, textarea, [tabindex]:not([tabindex="-1"])').length)
  for (let presses = 0; seen.size < count; presses++) {
    if (presses >= limit) {
      const now = (await stops()) * 2
      if (presses >= now) break
      limit = now
    }
    await page.keyboard.press(key)
    const index = await page.evaluate(() => document.activeElement?.getAttribute('data-e2e-control') ?? null)
    if (index !== null) seen.add(Number(index))
  }
  return [...Array(count).keys()].filter((i) => !seen.has(i))
}

const screens: [string, string][] = [
  ['Home', '/'],
  ['Explore', '/explore'],
  ['Search', '/search'],
  ['Library', '/library'],
  ['Live TV', '/live'],
  ['Settings', '/settings#appearance'],
  ['A film’s page', '/title/movie/157336'],
]

test.describe('tab order', () => {
  for (const [name, path] of screens) {
    test(`${name}: Tab reaches every control`, async ({ boot, page, browserName }) => {
      await boot(path)
      // Pause the lead before marking its links so another slide cannot replace them during the Tab walk.
      if (path === '/') await page.getByRole('button', { name: 'Stop automatic rotation' }).press('Enter')
      // Let the page finish drawing and loading what is near the screen, or controls arrive mid-walk.
      await page.waitForLoadState('networkidle')
      const count = await markControls(page)
      expect(count).toBeGreaterThan(8)
      const missed = await tabThroughAll(page, count, count * 2 + 40, tabKey(browserName))
      const names = await page.evaluate((ids) => ids.map((i) => document.querySelector(`[data-e2e-control="${i}"]`)?.outerHTML.slice(0, 120)), missed)
      expect(names, 'controls Tab never reached').toEqual([])
    })
  }

  test('the first Tab stop is a skip link that moves focus to the page', async ({ boot, page, browserName }) => {
    await boot('/library')
    await page.keyboard.press(tabKey(browserName))
    const skip = page.getByRole('link', { name: 'Skip to Content' })
    await expect(skip).toBeFocused()
    await page.keyboard.press('Enter')
    await expect(page.locator('main')).toBeFocused()
  })

  test('the focused control always looks different from the same control unfocused', async ({ boot, page, browserName }) => {
    await boot('/')
    await page.waitForLoadState('networkidle')
    await page.mouse.move(0, 0)
    await renderHomeShelves(page, browserName)
    const same: string[] = []
    for (let i = 0; i < 25; i++) {
      await page.keyboard.press(tabKey(browserName))
      const target = await page.evaluateHandle(() => document.activeElement as HTMLElement)
      const label = await target.evaluate((el) => el.getAttribute('aria-label') ?? el.textContent?.trim().slice(0, 40) ?? el.tagName)
      await settle(page)
      const box = (await target.asElement()!.boundingBox())!
      // A frame, a ring or a colour change can sit just outside the control's box: look a little wider.
      const clip = { x: Math.max(0, box.x - 8), y: Math.max(0, box.y - 8), width: box.width + 16, height: box.height + 16 }
      const focused = await page.screenshot({ clip })
      await target.evaluate((el) => el.blur())
      const unfocused = await page.screenshot({ clip })
      await target.evaluate((el) => el.focus())
      if (focused.equals(unfocused)) same.push(label)
    }
    expect(same, 'controls whose look does not change when they take focus').toEqual([])
  })

  test('Tab moves on from a poster to its More button, which opens a menu that Escape closes', async ({ boot, page, browserName }) => {
    await boot('/')
    const shelf = page.getByRole('region', { name: 'Watchlist' })
    await shelf.getByRole('link', { name: /^Shōgun/ }).focus()
    await page.keyboard.press(tabKey(browserName))
    const more = shelf.getByRole('button', { name: 'More options for Shōgun' })
    await expect(more).toBeFocused()
    await page.keyboard.press('Enter')
    await expect(page.getByRole('menu')).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(page.getByRole('menu')).toHaveCount(0)
    await expect(more).toBeFocused()
  })
})

test.describe('shortcuts', () => {
  test('? opens the list of shortcuts and Escape closes it', async ({ boot, page }) => {
    await boot('/')
    await expect(async () => {
      await page.keyboard.press('?')
      await expect(page.getByRole('dialog')).toBeVisible({ timeout: 500 })
    }).toPass()
    await expect(page.getByRole('dialog').getByText('Play or pause')).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(page.getByRole('dialog')).toHaveCount(0)
  })

  for (const [keys, path] of [
    ['e', '/explore'],
    ['l', '/library'],
    ['t', '/live'],
    ['s', '/settings'],
    ['h', '/'],
  ] as const) {
    test(`G then ${keys.toUpperCase()} goes to ${path}`, async ({ boot, page }) => {
      await boot(path === '/' ? '/explore' : '/')
      await expect(async () => {
        await page.keyboard.press('g')
        await page.keyboard.press(keys)
        await expect(page).toHaveURL(new RegExp(`${path === '/' ? '/$' : path}`), { timeout: 500 })
      }).toPass()
    })
  }

  test('arrow keys move horizontally across shelves and across the Explore grid', async ({ boot, page }) => {
    test.skip(!!test.info().project.metadata.phone, 'Desktop keyboard list navigation')
    await boot('/')
    const shelf = page.getByRole('region', { name: 'Trending Movies' })
    await shelf.scrollIntoViewIfNeeded()
    const links = shelf.getByRole('link')
    const first = links.nth(1) // nth(0) is "See all Trending Movies" / header link
    const second = links.nth(2)
    await first.focus()
    await expect(first).toBeFocused()
    await page.keyboard.press('ArrowRight')
    await expect(second).toBeFocused()
    await page.keyboard.press('ArrowLeft')
    await expect(first).toBeFocused()

    const forward = shelf.getByRole('button', { name: 'Scroll Trending Movies forward' })
    await expect(forward).toBeVisible()
    await forward.click()
    await expect.poll(() => shelf.locator('ul').evaluate((el) => el.scrollLeft)).toBeGreaterThan(0)

    await boot('/explore')
    const grid = page.getByRole('list', { name: 'Movies' })
    const card0 = grid.getByRole('listitem').nth(0).getByRole('link')
    const card1 = grid.getByRole('listitem').nth(1).getByRole('link')
    await card0.focus()
    await page.keyboard.press('ArrowRight')
    await expect(card1).toBeFocused()
    await page.keyboard.press('ArrowLeft')
    await expect(card0).toBeFocused()
  })

  test('custom Select opens with Enter, moves with arrows, and Escape returns focus', async ({ boot, page }) => {
    await boot('/settings#appearance')
    const combo = page.getByRole('combobox', { name: 'Opening Tab' })
    await combo.focus()
    await page.keyboard.press('Enter')
    const listbox = page.getByRole('listbox', { name: 'Opening Tab' })
    await expect(listbox).toBeVisible()
    await page.keyboard.press('ArrowDown')
    await page.keyboard.press('Escape')
    await expect(listbox).toHaveCount(0)
    await expect(combo).toBeFocused()
  })

  test('typing in a field never triggers a shortcut', async ({ boot, page }) => {
    await boot('/search')
    await page.getByRole('searchbox', { name: 'Search' }).click()
    await page.keyboard.type('gl?e')
    await expect(page.getByRole('searchbox', { name: 'Search' })).toHaveValue('gl?e')
    await expect(page).toHaveURL(/\/search/)
    await expect(page.getByRole('dialog')).toHaveCount(0)
  })
})

test('Tab and Shift+Tab leave the year menu at its trigger inside Filters', async ({ boot, page }) => {
  await boot('/explore')
  const filters = page.getByRole('button', { name: 'Filters' })
  await filters.click()
  const from = page.getByRole('combobox', { name: 'From Year' })
  const to = page.getByRole('combobox', { name: 'To Year' })
  await from.focus()
  await settle(page)
  await page.keyboard.press('Enter')
  const options = page.getByRole('listbox')
  await expect(options).toBeVisible()
  await page.keyboard.press('End')
  await expect(options.getByRole('option').last()).toBeFocused()
  await page.keyboard.press('Tab')
  await expect(options).toHaveCount(0)
  await expect(to).toBeFocused()
  await page.keyboard.press('Enter')
  await page.keyboard.press('Shift+Tab')
  await expect(from).toBeFocused()
  await page.keyboard.press('Enter')
  await page.keyboard.press('Escape')
  await expect(from).toBeFocused()
  await page.keyboard.press('Escape')
  await expect(filters).toBeFocused()
})

test('scrolling the container dismisses Select but scrolling its options keeps it open', async ({ boot, page }) => {
  // The entire sheet can fit on a desktop, leaving nothing to scroll.
  await page.setViewportSize({ width: page.viewportSize()!.width, height: 540 })
  await boot('/explore')
  await page.getByRole('button', { name: 'Filters' }).click()
  await settle(page)
  const from = page.getByRole('combobox', { name: 'From Year' })
  await from.click()
  const menu = page.getByRole('listbox')
  await menu.evaluate((el) => el.scrollBy(0, 160))
  await expect.poll(() => menu.evaluate((el) => el.scrollTop)).toBeGreaterThan(0)
  const moved = await from.evaluate((el) => {
    const sheet = el.closest('fieldset')!.parentElement!
    const before = sheet.scrollTop
    // As the viewer's wheel does it: a page that moves by itself takes the menu along (settings.spec.ts).
    sheet.dispatchEvent(new WheelEvent('wheel', { bubbles: true, deltaY: 50 }))
    sheet.scrollTop += before >= 50 ? -50 : 50
    return Math.abs(sheet.scrollTop - before)
  })
  expect(moved).toBeGreaterThan(0)
  await expect(menu).toHaveCount(0)
  await expect(from).toBeFocused()
})

test('Home and End navigate past the mounted poster rows', async ({ boot, page }) => {
  // A short viewport puts the other end of the list beyond the overscan.
  await page.setViewportSize({ width: 360, height: 300 })
  await boot('/explore')
  const grid = page.getByRole('list', { name: 'Movies' })
  const links = grid.getByRole('link')
  await expect(links.first()).toBeVisible()
  const first = await links.first().getAttribute('href')
  const mounted = await links.evaluateAll((all) => all.map((link) => link.getAttribute('href')))
  await links.first().focus()
  await page.keyboard.press('End')
  // The last one loaded when End was pressed: reaching it loads more below, and focus stays where it was put.
  const focused = grid.locator('a:focus')
  await expect(focused).toHaveCount(1)
  await expect.poll(async () => mounted.includes(await focused.getAttribute('href'))).toBe(false)
  await page.keyboard.press('Home')
  await expect(links.first()).toHaveAttribute('href', first!)
  await expect(links.first()).toBeFocused()
})
