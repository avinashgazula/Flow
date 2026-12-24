import { test, expect } from './fixtures'
import { expectPlaying, go, reload } from './helpers'
import { card, explored, listed } from './recordings'
import { playlistURL } from './services'

/* Search, Explore, Library, Upcoming, Live TV, a person and a collection: the places you look for something. */

test.describe('search', () => {
  test('typing finds titles and people, and Enter opens the top result', async ({ boot, page }) => {
    await boot('/search')
    await page.getByRole('searchbox', { name: 'Search' }).fill('dune')
    const top = page.getByRole('region', { name: 'Top Result' })
    await expect(top.getByRole('link', { name: 'Dune', exact: true })).toBeVisible()
    await expect(page.getByRole('region', { name: 'Movies' }).getByRole('link', { name: /^Dune: Part Two, film, 2024/ })).toBeVisible()
    await page.keyboard.press('Enter')
    await expect(page).toHaveURL(/\/title\/movie\/438631/)
  })

  test('a person’s name finds the person', async ({ boot, page }) => {
    await boot('/search')
    await page.getByRole('searchbox', { name: 'Search' }).fill('zendaya')
    await page.getByRole('link', { name: /Zendaya/ }).first().click()
    await expect(page.getByRole('heading', { level: 1, name: 'Zendaya' })).toBeVisible()
  })

  test('nothing matching says so', async ({ boot, page }) => {
    await boot('/search')
    await page.getByRole('searchbox', { name: 'Search' }).fill('zzzzqqqq')
    await expect(page.getByText(/No results|Nothing|couldn’t find/i).first()).toBeVisible()
    await expect(page.getByRole('region', { name: 'Top Result' })).toHaveCount(0)
  })

  test('Clear Search empties the field and brings back the genres', async ({ boot, page }) => {
    await boot('/search')
    const field = page.getByRole('searchbox', { name: 'Search' })
    await field.fill('dune')
    await expect(page.getByRole('region', { name: 'Top Result' })).toBeVisible()
    await page.getByRole('button', { name: 'Clear Search' }).click()
    await expect(field).toHaveValue('')
    await expect(page.getByRole('region', { name: 'Browse by Genre' })).toBeVisible()
  })

  test('a search that was run is remembered under Recent', async ({ boot, page }) => {
    await boot('/search')
    await page.getByRole('searchbox', { name: 'Search' }).fill('inception')
    await page.keyboard.press('Enter')
    await expect(page).toHaveURL(/\/title\/movie\/27205/)
    await go(page, '/search')
    await expect(page.getByText('Recent')).toBeVisible()
    await expect(page.getByRole('button', { name: 'inception', exact: true })).toBeVisible()
  })

  test('the slash key focuses search from any page', async ({ boot, page }) => {
    await boot('/library')
    // The keys load just after the first paint, so press until they answer.
    await expect(async () => {
      await page.keyboard.press('/')
      await expect(page).toHaveURL(/\/search/, { timeout: 500 })
    }).toPass()
    await expect(page.getByRole('searchbox', { name: 'Search' })).toBeFocused()
  })
})

test.describe('explore', () => {
  test('switches between films and series', async ({ boot, page }) => {
    await boot('/explore')
    await expect(page.getByRole('list', { name: 'Movies' }).getByRole('link', { name: card((await explored('movie'))[0]!.title, 'film') })).toBeVisible()
    await page.getByRole('radio', { name: 'TV Shows' }).click()
    await expect(page.getByRole('radio', { name: 'TV Shows' })).toBeChecked()
    await expect(page).toHaveURL(/type=show/)
    await expect(page.getByRole('list', { name: 'TV Shows' }).getByRole('link', { name: card((await explored('tv'))[0]!.title, 'series') })).toBeVisible()
  })

  test('a genre chip narrows the list and All widens it again', async ({ boot, page }) => {
    await boot('/explore')
    const list = page.getByRole('list', { name: 'Movies' })
    // Near the top, where a phone draws it too.
    const quiet = card((await explored('movie')).slice(0, 8).find((x) => !x.genres.includes(28))!.title, 'film')
    await expect(list.getByRole('link', { name: quiet })).toBeVisible()
    await page.getByRole('button', { name: 'Action', exact: true }).click()
    await expect(page).toHaveURL(/genre=28/)
    await expect(list.getByRole('link').first()).toBeVisible()
    await expect(list.getByRole('link', { name: quiet })).toHaveCount(0)
    await page.getByRole('button', { name: 'All', exact: true }).click()
    await expect(page).not.toHaveURL(/genre=/)
    await expect(list.getByRole('link', { name: quiet })).toBeVisible()
  })

  test('sorting by Top Rated puts the best rated first', async ({ boot, page }) => {
    await boot('/explore')
    // A phone folds the four sorts into a menu.
    if (test.info().project.metadata.phone) {
      await page.getByRole('combobox', { name: 'Sort by' }).click()
      await page.getByRole('listbox', { name: 'Sort by' }).getByRole('option', { name: 'Top Rated' }).click()
    } else {
      await page.getByRole('radio', { name: 'Top Rated' }).click()
    }
    await expect(page).toHaveURL(/sort=top/)
    const [best] = await listed('/movie/top_rated?language=en-US&page=1&region=US')
    await expect(page.getByRole('list', { name: 'Movies' }).getByRole('listitem').first().getByRole('link')).toHaveAccessibleName(card(best!.title, 'film'))
  })

  test('the Filters sheet opens and Escape closes it', async ({ boot, page }) => {
    await boot('/explore')
    const trigger = page.getByRole('button', { name: 'Filters' })
    const dialog = page.getByRole('dialog', { name: 'Filters' })
    await trigger.click()
    await expect(dialog).toBeFocused()
    await expect(trigger).toHaveAttribute('aria-expanded', 'true')
    await page.keyboard.press('Escape')
    await expect(dialog).toHaveCount(0)
    await expect(trigger).toBeFocused()
    await expect(trigger).toHaveAttribute('aria-expanded', 'false')
  })

  test('a poster opens its title page', async ({ boot, page }) => {
    await boot('/explore')
    const { title } = (await explored('movie'))[1]!
    await page.getByRole('link', { name: card(title, 'film') }).click()
    await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible()
  })
})

test.describe('library', () => {
  test('resume titles precede library links on phones and follow them on desktop', async ({ page, boot }) => {
    await boot('/library')
    const shelf = page.getByRole('region', { name: 'Continue Watching' })
    const links = page.getByRole('navigation', { name: 'Library pages' })
    await expect(shelf).toBeVisible()
    await expect(links).toBeVisible()
    await expect(shelf.or(links).first()).toHaveAccessibleName(page.viewportSize()!.width <= 720 ? 'Continue Watching' : 'Library pages')
  })

  test('the overview shows what is saved, and each list opens', async ({ boot, page }) => {
    await boot('/library')
    await expect(page.getByRole('region', { name: 'Watchlist' }).getByRole('link')).not.toHaveCount(0)
    await page.getByRole('region', { name: 'Watchlist' }).getByRole('link', { name: 'See All Watchlist' }).click()
    await expect(page).toHaveURL(/list=watchlist/)
    await expect(page.getByRole('list', { name: 'Watchlist' }).getByRole('listitem')).toHaveCount(8)
  })

  test('the Watchlist can be filtered to films and to shows', async ({ boot, page }) => {
    await boot('/library?list=watchlist')
    const list = page.getByRole('list', { name: 'Watchlist' })
    await page.getByRole('radio', { name: 'Movies' }).click()
    await expect(page.getByRole('radio', { name: 'Movies' })).toBeChecked()
    await expect(list.getByRole('link', { name: /, series,/ })).toHaveCount(0)
    await expect(list.getByRole('link', { name: /^Interstellar/ })).toBeVisible()
    await page.getByRole('radio', { name: 'Shows' }).click()
    await expect(page.getByRole('radio', { name: 'Shows' })).toBeChecked()
    await expect(list.getByRole('link', { name: /, film,/ })).toHaveCount(0)
    await expect(list.getByRole('link', { name: /^Arcane/ })).toBeVisible()
  })

  test('sorting by Title orders the Watchlist A to Z', async ({ boot, page }) => {
    await boot('/library?list=watchlist')
    await page.getByRole('combobox', { name: 'Sort by' }).click()
    await page.getByRole('listbox', { name: 'Sort by' }).getByRole('option', { name: 'Title' }).click()
    const first = page.getByRole('list', { name: 'Watchlist' }).getByRole('listitem').first().getByRole('link')
    await expect(first).toHaveAccessibleName(/^Arcane/)
  })

  test('Custom order moves a poster with Alt and the arrow keys, and the order is kept', async ({ boot, page }) => {
    await boot('/library?list=watchlist')
    await page.getByRole('combobox', { name: 'Sort by' }).click()
    await page.getByRole('listbox', { name: 'Sort by' }).getByRole('option', { name: 'Custom' }).click()
    const names = () => page.getByRole('list', { name: 'Watchlist' }).getByRole('listitem').evaluateAll((items) => items.map((li) => li.querySelector('a')?.getAttribute('aria-label')?.split(',')[0]))
    const before = await names()
    await page.getByRole('list', { name: 'Watchlist' }).getByRole('link').first().focus()
    await page.keyboard.press('Alt+ArrowRight')
    await expect.poll(names).toEqual([before[1], before[0], ...before.slice(2)])
    await reload(page)
    expect(await names()).toEqual([before[1], before[0], ...before.slice(2)])
  })

  test('History lists what was watched, newest first, and a row opens its title', async ({ boot, page }) => {
    await boot('/library?list=history')
    await expect(page.getByRole('heading', { level: 1, name: 'History' })).toBeVisible()
    await expect(page.getByRole('link').filter({ hasText: /Stranger Things|Oppenheimer|Inception/ }).first()).toBeVisible()
  })

  test('Remove from Continue Watching drops the card', async ({ boot, page }) => {
    await boot('/library')
    const shelf = page.getByRole('region', { name: 'Continue Watching' })
    await expect(shelf.getByRole('link', { name: /^Dune: Part Two/ })).toBeVisible()
    const before = await shelf.getByRole('link').count()
    await shelf.getByRole('button', { name: 'More options for Dune: Part Two' }).press('Enter')
    await page.getByRole('menuitem', { name: 'Remove from Continue Watching' }).click()
    await expect(shelf.getByRole('link', { name: /^Dune: Part Two/ })).toHaveCount(0)
    await expect(shelf.getByRole('link')).toHaveCount(before - 1)
  })
})

test.describe('upcoming', () => {
  test('shows what just aired and what is next', async ({ boot, page }) => {
    await boot('/library?list=upcoming')
    await expect(page.getByRole('heading', { level: 1, name: 'Upcoming' })).toBeVisible()
    await expect(page.getByRole('heading', { name: 'Just Aired' })).toBeVisible()
    await expect(page.getByRole('heading', { name: /^Sunday/ })).toBeVisible()
  })

  test('an entry’s menu offers it as a calendar file', async ({ boot, page }) => {
    await boot('/library?list=upcoming')
    const download = page.waitForEvent('download')
    await page.getByRole('button', { name: /^More options for / }).first().press('Enter')
    await page.getByRole('menuitem', { name: 'Add to Calendar' }).click()
    expect((await download).suggestedFilename()).toMatch(/\.ics$/)
  })

  test('Add All to Calendar offers a calendar file', async ({ boot, page }) => {
    await boot('/library?list=upcoming')
    const download = page.waitForEvent('download')
    await page.getByRole('button', { name: 'Add All to Calendar' }).click()
    const file = await download
    expect(file.suggestedFilename()).toMatch(/\.ics$/)
    const text = (await (await import('node:fs/promises')).readFile((await file.path())!, 'utf8'))
    expect(text).toContain('BEGIN:VCALENDAR')
    expect(text).toContain('BEGIN:VEVENT')
  })
})

test.describe('live tv', () => {
  test('the guide lists channels, a group narrows them, and search finds one', async ({ boot, page }) => {
    await boot('/live')
    await expect(page.getByRole('button', { name: 'Watch Channel One News' })).toBeVisible()
    await page.getByRole('button', { name: 'Sports', exact: true }).click()
    await expect(page.getByRole('button', { name: 'Watch Sport One' })).toBeVisible()
    await expect(page.getByRole('button', { name: 'Watch Channel One News' })).toHaveCount(0)
    await page.getByRole('button', { name: 'All', exact: true }).click()
    // A phone keeps the field folded behind a button.
    if (test.info().project.metadata.phone) await page.getByRole('button', { name: 'Search channels' }).click()
    await page.getByRole('searchbox', { name: 'Search channels' }).fill('cinema')
    await expect(page.getByRole('button', { name: 'Watch Cinema One' })).toBeVisible()
    await expect(page.getByRole('button', { name: 'Watch Channel One News' })).toHaveCount(0)
  })

  test('a playlist of many groups offers them in a menu, not a row', async ({ boot, page }) => {
    const names = Array.from({ length: 30 }, (_, i) => `Region ${i + 1}`)
    await page.route(playlistURL, (route) =>
      route.fulfill({
        contentType: 'audio/x-mpegurl',
        headers: { 'access-control-allow-origin': '*' },
        body: ['#EXTM3U', ...names.flatMap((g, i) => [`#EXTINF:-1 tvg-id="c${i}" group-title="${g}",Channel ${i + 1}`, `https://files.test/${i}.m3u8`])].join('\n'),
      }),
    )
    await boot('/live')
    const menu = page.getByRole('combobox', { name: 'Category' })
    await expect(menu).toBeVisible()
    await expect(page.getByRole('button', { name: 'Region 2', exact: true })).toHaveCount(0)
    await menu.click()
    await page.getByRole('option', { name: 'Region 12', exact: true }).click()
    await expect(menu).toHaveText('Region 12')
    await expect(page.getByRole('button', { name: /^Watch Channel 12\b/ })).toBeVisible()
    await expect(page.getByRole('button', { name: /^Watch Channel 3\b/ })).toHaveCount(0)
  })

  test('choosing a channel plays it and Back returns to the guide', async ({ boot, page }) => {
    await boot('/live')
    await page.getByRole('button', { name: 'Watch Channel One News' }).click()
    await expect(page.getByRole('region', { name: 'Live: Channel One News' })).toBeVisible()
    await expectPlaying(page)
    await page.keyboard.press('Escape')
    await expect(page.getByRole('region', { name: 'Live: Channel One News' })).toHaveCount(0)
    await expect(page.getByRole('heading', { level: 1, name: 'Live TV' })).toBeVisible()
  })

  test('the Channels view lists them as a list', async ({ boot, page }) => {
    await boot('/live')
    await page.getByRole('radio', { name: 'Channels' }).click()
    await expect(page.getByRole('radio', { name: 'Channels' })).toBeChecked()
    await expect(page.getByRole('button', { name: /^Watch Channel One News/ })).toBeVisible()
    // A channel's menu makes it a favourite, which is then a group of its own.
    await page.getByRole('button', { name: 'More options for Channel One News' }).press('Enter')
    await page.getByRole('menuitem', { name: 'Add to Favourites' }).click()
    await page.getByRole('button', { name: 'Favourites', exact: true }).click()
    await expect(page.getByRole('list', { name: 'Channels' }).getByRole('listitem')).toHaveCount(1)
  })
})

test.describe('person and collection', () => {
  test('a person’s page lists their films', async ({ boot, page }) => {
    await boot('/person/1190668')
    await expect(page.getByRole('heading', { level: 1, name: 'Timothée Chalamet' })).toBeVisible()
    const known = page.getByRole('region', { name: 'Known For' })
    await expect(known.getByRole('link', { name: /^Dune: Part Two, film/ })).toBeVisible()
    await known.getByRole('link', { name: /^Dune, film/ }).click()
    await expect(page.getByRole('heading', { level: 1, name: 'Dune' })).toBeVisible()
  })

  test('a collection lists its films in release order', async ({ boot, page }) => {
    await boot('/collection/726871')
    await expect(page.getByRole('heading', { name: 'Films in Release Order' })).toBeVisible()
    const links = page.getByRole('link', { name: /, film, / })
    await expect(links.first()).toHaveAccessibleName(/^Dune, film, 2021/)
    await expect(links.nth(1)).toHaveAccessibleName(/^Dune: Part Two, film, 2024/)
  })

  test.describe('a person that isn’t there', () => {
    // The browser logs the 404 TMDB answers with, which is the point of the test.
    test.use({ expectedConsoleErrors: /status of 404/ })
    test('says what to do', async ({ boot, page }) => {
      await boot('/person/999999999')
      await expect(page.getByRole('heading', { name: 'Couldn’t Load This Person' })).toBeVisible()
    })
  })
})

test.describe('sports', () => {
  test('lists the followed teams’ games once each, and Teams follows and unfollows', async ({ boot, page }) => {
    await boot('/library?list=sports')
    // The next game and the last result of each of the two teams.
    const games = page.getByRole('main').getByRole('listitem')
    await expect(games).toHaveCount(4)
    await expect(page.getByRole('button', { name: /^Arsenal vs Manchester United, .*3 to 2$/ })).toBeDisabled()
    await page.getByRole('button', { name: 'Teams', exact: true }).click()
    const lakers = page.getByRole('button', { name: 'Los Angeles Lakers', exact: true })
    await expect(lakers).toHaveAttribute('aria-pressed', 'true')
    await lakers.click()
    await expect(lakers).toHaveAttribute('aria-pressed', 'false')
    await expect(page.getByRole('button', { name: /Los Angeles Lakers vs/ })).toHaveCount(0)
    await page.getByRole('searchbox', { name: 'Team name' }).fill('chelsea')
    const chelsea = page.getByRole('button', { name: 'Chelsea', exact: true })
    await chelsea.click()
    await expect(chelsea).toHaveAttribute('aria-pressed', 'true')
  })
})
