import { readFile, writeFile } from 'node:fs/promises'
import { test, expect } from './fixtures'
import { chooseMode, go, reload } from './helpers'

/* Settings: every page opens, search lands on a row, a change survives a reload, and a setup exported from here comes
   back after everything is cleared. */

const pages = [
  ['appearance', 'Appearance'],
  ['catalogue', 'Home & Catalogue'],
  ['playback', 'Playback'],
  ['sources', 'Sources & Servers'],
  ['livetv', 'Live TV'],
  ['account', 'Account & Sync'],
  ['data', 'Data & About'],
] as const

const isPhone = () => !!test.info().project.metadata.phone

test.describe('stream proxy', () => {
  test.use({
    expectedConsoleErrors: /Failed to load resource: the server responded with a status of 403 \(Forbidden\)/,
  })

test('tests a draft proxy without saving it or exposing the failing URL', async ({ boot, page }) => {
  await boot('/settings#playback')
  const input = page.getByRole('textbox', { name: 'Stream proxy address' })
  const original = await input.inputValue()
  const sample = await readFile('src/lib/remux/__fixtures__/bars.mkv')
  await page.route('**/test-proxy?*', route => {
    const request = route.request()
    const url = new URL(request.url())
    expect(request.headers().range).toBe('bytes=1-16')
    expect(url.searchParams.get('url')).toMatch(/^https:\/\/github.com\/avinashgazula\/Flow\/raw\//)
    const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Expose-Headers': 'Content-Range, X-Flow-Proxy-Hops' }
    if (url.searchParams.has('denied')) return route.fulfill({ status: 403, headers: { ...cors, 'X-Flow-Proxy-Hops': 'sample 302, private not allowed' }, body: 'private' })
    return route.fulfill({ status: 206, headers: { ...cors, 'Content-Range': 'bytes 1-16/' + sample.length }, body: sample.subarray(1, 17) })
  })
  const proxy = 'https://proxy.example/test-proxy'
  const check = page.getByRole('button', { name: 'Test Connection', exact: true })
  await input.fill(proxy)
  await check.click()
  await expect(page.getByText(/followed the sample redirect/)).toBeVisible()
  await input.fill(proxy + '?denied=1')
  await expect(page.getByText(/followed the sample redirect/)).toHaveCount(0)
  await check.click()
  await expect(page.getByText(/blocked a redirect/)).toBeVisible()
  await expect(page.getByText(/private not allowed/)).toHaveCount(0)
  await page.reload()
  await expect(input).toHaveValue(original)
})
})

test.describe('pages', () => {
  for (const [id, title] of pages) {
    test(`${title} opens from the list and has its own address (#${id})`, async ({ boot, page }) => {
      await boot('/settings')
      const list = page.getByRole('navigation', { name: 'Settings pages' })
      // A phone's list rows carry a line about what each page holds, after the name.
      await list.getByRole('link', { name: new RegExp(`^${title}`) }).click()
      await expect(page).toHaveURL(new RegExp(`/settings#${id}$`))
      await expect(page.getByRole('region', { name: title, exact: true })).toBeVisible()
      if (isPhone()) {
        await expect(page.getByRole('heading', { level: 1, name: title, exact: true })).toBeVisible()
        await page.locator('main').getByRole('link', { name: 'Settings', exact: true }).click()
        await expect(page).toHaveURL(/\/settings$/)
        await expect(page.getByRole('navigation', { name: 'Settings pages' })).toBeVisible()
      }
    })

    test(`${title} opens straight from its address`, async ({ boot, page }) => {
      await boot(`/settings#${id}`)
      await expect(page.getByRole('region', { name: title, exact: true })).toBeVisible()
    })
  }

  test('legacy section hashes open their consolidated page', async ({ boot, page }) => {
    await boot('/settings#addons')
    await expect(page.getByRole('region', { name: 'Sources & Servers', exact: true })).toBeVisible()
    await boot('/settings#about')
    await expect(page.getByRole('region', { name: 'Data & About', exact: true })).toBeVisible()
  })

  test('the browser’s Back button returns from a page to the list on a phone and to the last page on a desktop', async ({ boot, page }) => {
    await boot('/settings')
    await page.getByRole('navigation', { name: 'Settings pages' }).getByRole('link', { name: /^Playback/ }).click()
    await expect(page).toHaveURL(/#playback$/)
    await page.goBack()
    await expect(page).not.toHaveURL(/#playback/)
    if (isPhone()) await expect(page.getByRole('navigation', { name: 'Settings pages' })).toBeVisible()
    else await expect(page.getByRole('region', { name: 'Appearance', exact: true })).toBeVisible()
  })
})

test.describe('search', () => {
  test('finds a setting by what it does and lands on its page with the row marked', async ({ boot, page }) => {
    await boot('/settings')
    await page.getByRole('combobox', { name: 'Search Settings' }).fill('dolby')
    const results = page.getByRole('listbox', { name: 'Matching settings' })
    await expect(results.getByRole('group', { name: 'Playback' }).getByRole('option', { name: /^Never Use Dolby Vision/ })).toBeVisible()
    await results.getByRole('option', { name: /^Never Use Dolby Vision/ }).click()
    await expect(page).toHaveURL(/#playback$/)
    const row = page.getByRole('switch', { name: 'Never use Dolby Vision' })
    await expect(row).toBeVisible()
    await expect(row).toBeInViewport()
  })

  test('arrow keys and Enter pick a result', async ({ boot, page }) => {
    await boot('/settings')
    const field = page.getByRole('combobox', { name: 'Search Settings' })
    await field.fill('never use dolby')
    await expect(page.getByRole('listbox', { name: 'Matching settings' }).getByRole('option').first()).toBeVisible()
    await page.keyboard.press('Enter')
    await expect(page).toHaveURL(/#playback$/)
    await expect(page.getByRole('switch', { name: 'Never use Dolby Vision' })).toBeInViewport()
  })

  test('a search with no match says so, and clearing it brings the pages back', async ({ boot, page }) => {
    await boot('/settings')
    await page.getByRole('combobox', { name: 'Search Settings' }).fill('qqqqzzzz')
    await expect(page.getByRole('option')).toHaveCount(0)
    await expect(page.getByText('Nothing in Settings matches “qqqqzzzz”.', { exact: false })).toBeVisible()
    await page.getByRole('button', { name: 'Clear Search' }).click()
    await expect(page.getByRole('navigation', { name: 'Settings pages' })).toBeVisible()
  })
})

test.describe('changes stick', () => {
  test('a switch changed on one visit is as it was left on the next, and does what it says', async ({ boot, page }) => {
    await boot('/settings#appearance')
    const reviews = page.getByRole('switch', { name: 'Reviews' })
    await expect(reviews).toBeChecked()
    await reviews.click()
    await expect(reviews).not.toBeChecked()
    await reload(page)
    await expect(page.getByRole('switch', { name: 'Reviews' })).not.toBeChecked()
    // Title pages follow: with Reviews off there is no Reviews section.
    await go(page, '/title/movie/693134')
    await expect(page.getByRole('heading', { level: 1, name: 'Dune: Part Two' })).toBeVisible()
    await expect(page.getByRole('heading', { name: 'Reviews', exact: true })).toHaveCount(0)
  })

  test('a menu stays with its button when the page moves by itself, and goes when the viewer scrolls', async ({ boot, page }) => {
    await boot('/settings#appearance')
    const button = page.getByRole('combobox', { name: 'Opening Tab' })
    const menu = page.getByRole('listbox', { name: 'Opening Tab' })
    const gap = async () => (await menu.boundingBox())!.y - (await button.boundingBox())!.y
    await button.click()
    await expect(menu).toBeVisible()
    // The menu grows into place as it opens.
    await menu.evaluate((el) => Promise.all(el.getAnimations().map((a) => a.finished)))
    const before = await gap()
    const moved = await button.evaluate((el) => {
      const from = el.getBoundingClientRect().top
      window.scrollBy(0, window.scrollY > 40 ? -30 : 30)
      return Math.abs(el.getBoundingClientRect().top - from)
    })
    expect(moved, 'the page moved').toBeGreaterThan(10)
    // A slow machine tells the page it has scrolled only once it has painted.
    await expect.poll(async () => Math.abs((await gap()) - before)).toBeLessThan(2)
    await page.waitForTimeout(200)
    await expect(menu).toBeVisible()
    // WebKit on a phone has no wheel to turn.
    if (!page.viewportSize() || page.viewportSize()!.width > 600) {
      await page.mouse.move(20, 400)
      await page.mouse.wheel(0, 120)
      await expect(menu).toBeHidden()
    }
  })

  test('a menu choice (Opening Tab) is kept and the front address then opens there', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await page.getByRole('combobox', { name: 'Opening Tab' }).click()
    await page.getByRole('listbox', { name: 'Opening Tab' }).getByRole('option', { name: 'Library' }).click()
    await reload(page)
    await expect(page.getByRole('combobox', { name: 'Opening Tab' })).toHaveAttribute('data-value', /library/i)
    // The front address redirects to the opening tab as it loads, which Firefox reports as the first load aborted.
    await go(page, '/')
    await expect(page).toHaveURL(/\/library/)
  })

  test('Light or Dark changes the page at once and the choice is kept', async ({ boot, page }) => {
    await boot('/settings#appearance')
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'light')
    await chooseMode(page, 'Dark')
    await reload(page)
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
  })
})

test.describe('setup file', () => {
  test('Export Setup, clear everything, then Import brings the settings back', async ({ boot, page }, testInfo) => {
    await boot('/settings#playback')
    await page.getByRole('combobox', { name: 'Audio language' }).click()
    await page.getByRole('listbox', { name: 'Audio language' }).getByRole('option', { name: 'Spanish' }).click()
    await page.getByRole('combobox', { name: 'Preferred quality' }).click()
    await page.getByRole('listbox', { name: 'Preferred quality' }).getByRole('option', { name: '720p' }).click()

    await go(page, '/settings#data')
    const download = page.waitForEvent('download')
    await page.getByRole('button', { name: 'Export' }).first().click()
    const file = testInfo.outputPath('setup.json')
    await (await download).saveAs(file)
    const setup = JSON.parse(await readFile(file, 'utf8')) as unknown
    expect(JSON.stringify(setup)).toContain('720p')

    // Clear everything on this device: the confirm button asks twice.
    await page.getByRole('button', { name: 'Reset Everything' }).click()
    await page.getByRole('button', { name: 'Reset', exact: true }).last().click()
    await expect(page.getByText('Marquee is back to a fresh start.')).toBeVisible()
    await go(page, '/settings#playback')
    await expect(page.getByRole('combobox', { name: 'Preferred quality' })).toHaveAttribute('data-value', /1080/)

    await go(page, '/settings#data')
    await page.getByRole('button', { name: 'Import', exact: true }).first().click()
    const chooser = page.waitForEvent('filechooser')
    await page.getByRole('button', { name: 'Choose File' }).click()
    await (await chooser).setFiles(file)
    await expect(page.getByRole('heading', { name: 'This setup contains' })).toBeVisible()
    await page.getByRole('button', { name: 'Import and Replace My Setup' }).click()

    await go(page, '/settings#playback')
    await expect(page.getByRole('combobox', { name: 'Audio language' })).toHaveAttribute('data-value', /es|spanish/i)
    await expect(page.getByRole('combobox', { name: 'Preferred quality' })).toHaveAttribute('data-value', /720/)
  })

  test('a file that isn’t a setup is refused with what to do next', async ({ boot, page }, testInfo) => {
    await boot('/settings#data')
    const file = testInfo.outputPath('not-a-setup.json')
    await writeFile(file, '{"hello":"world"}')
    await page.getByRole('button', { name: 'Import', exact: true }).first().click()
    const chooser = page.waitForEvent('filechooser')
    await page.getByRole('button', { name: 'Choose File' }).click()
    await (await chooser).setFiles(file)
    await expect(page.getByRole('alert')).toContainText(/setup/i)
    await expect(page.getByRole('heading', { name: 'This setup contains' })).toHaveCount(0)
  })
})
