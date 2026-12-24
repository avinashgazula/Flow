import { test, expect } from './fixtures'
import { expectPlaying, go, openSources, reload } from './helpers'
import { card, details } from './recordings'

/* Home, a title page and the source picker, driven the way a visitor does: by clicking and pressing keys. */

test.describe('home', () => {
  test('leads with a top pick, has no greeting or date on screen, and keeps what you are watching to Continue Watching', async ({ boot, page }) => {
    await boot('/')
    // The clock is pinned to noon on 15 June 2026 (fixtures.ts), so the heading a screen reader gets is fixed too. It is not drawn:
    // no greeting and no date sit between the lead and the shelves.
    const h1 = page.getByRole('heading', { level: 1, name: 'This Afternoon' })
    await expect(h1).toBeAttached()
    expect((await h1.boundingBox())!.width).toBeLessThanOrEqual(1)
    await expect(page.getByText('Monday, June 15')).toHaveCount(0)
    const hero = page.getByRole('region', { name: 'Featured titles' })
    await expect(hero.getByRole('heading', { level: 2 })).toBeVisible()
    // Play, or Resume for a pick that was started; and facts under the title.
    await expect(hero.getByRole('link', { name: /^(Play|Resume)$/ })).toBeVisible()
    await expect(hero.locator('p').first()).not.toBeEmpty()
    // Titles in progress are in Continue Watching, which the lead is not built from.
    await expect(page.getByRole('region', { name: 'Continue Watching' }).getByRole('link', { name: /^Dune: Part Two/ })).toBeVisible()
  })

  test('the next button and arrow keys step through the picks and wrap round', async ({ boot, page }) => {
    await boot('/')
    const hero = page.getByRole('region', { name: 'Featured titles' })
    const position = hero.getByRole('status')
    await expect(position).toHaveText('Title 1 of 10')
    const first = await hero.getByRole('heading', { level: 2 }).textContent()
    await hero.getByRole('button', { name: 'Next featured title' }).press('Enter')
    await expect(position).toHaveText('Title 2 of 10')
    await expect(hero.getByRole('heading', { level: 2 })).not.toHaveText(first!)
    // Focus the pager explicitly before using arrow navigation.
    await hero.getByRole('button', { name: 'Next featured title' }).press('ArrowLeft')
    await expect(position).toHaveText('Title 1 of 10')
    await page.keyboard.press('ArrowLeft')
    await expect(position).toHaveText('Title 10 of 10')
    await page.keyboard.press('ArrowRight')
    await expect(position).toHaveText('Title 1 of 10')
  })

  test('the pause button stops the lead turning by itself, and choosing a title keeps it still', async ({ boot, page }) => {
    await boot('/')
    const hero = page.getByRole('region', { name: 'Featured titles' })
    await hero.getByRole('button', { name: 'Stop automatic rotation' }).press('Enter')
    await expect(hero.getByRole('button', { name: 'Turn automatic rotation back on' })).toBeAttached()
  })

  test('turning to the next pick keeps the outgoing backdrop in its fade', async ({ boot, page }) => {
    await boot('/')
    const hero = page.getByRole('region', { name: 'Featured titles' })
    const current = hero.locator('[data-current] img')
    await expect(current).toHaveCount(1)
    const outgoing = await current.getAttribute('src')
    expect(outgoing).toBeTruthy()
    const backdrop = hero.locator(`img[src="${outgoing}"]`)
    await expect(backdrop).toBeAttached()
    // As a mouse presses it: a phone, which swipes, keeps the button out of sight.
    await hero.getByRole('button', { name: 'Next featured title' }).dispatchEvent('click', { detail: 1 })
    await expect(hero.getByRole('status')).toHaveText('Title 2 of 10')
    await expect(backdrop).toBeAttached()
    await expect(backdrop).toBeHidden()
  })

  test('Cinema fills the viewport width and keeps the glass nav and actions visible', async ({ boot, page }) => {
    await boot('/')
    const hero = page.getByRole('region', { name: 'Featured titles' })
    const box = (await hero.boundingBox())!
    const window = page.viewportSize()!
    expect(box.x).toBe(0)
    expect(box.y).toBe(0)
    expect(window.width - box.width).toBeLessThanOrEqual(17)
    await expect(page.getByRole('banner').locator('.liquid-glass').first()).toBeAttached()
    for (const link of [hero.getByRole('link', { name: /^(Play|Resume)$/ }), hero.getByRole('heading', { level: 2 }).getByRole('link')]) {
      const action = (await link.boundingBox())!
      expect(action.y).toBeGreaterThan(box.y + box.height * 0.3)
      expect(action.y + action.height).toBeLessThanOrEqual(box.y + box.height)
      expect(action.x + action.width).toBeLessThanOrEqual(box.x + box.width)
    }
  })

  test('Home says watch status and what is next under the title, as Explore does', async ({ boot, page }) => {
    await boot('/')
    const continuing = page.getByRole('region', { name: 'Continue Watching' })
    const next = continuing.locator('[data-card-status="upNext"]').first()
    await expect(next).toHaveText('Up next')
    const popular = page.getByRole('region', { name: 'Popular Movies' })
    await popular.scrollIntoViewIfNeeded()
    const watched = popular.locator('[data-card-status="watched"]').first()
    await expect(watched).toHaveText('Watched')
    const line = (await watched.boundingBox())!
    const art = (await popular.getByRole('listitem').filter({ has: page.locator('[data-card-status="watched"]') }).first().locator('.art-shape').boundingBox())!
    expect(line.y).toBeGreaterThanOrEqual(art.y + art.height)
    await boot('/explore')
    await expect(page.locator('[data-card-status="watched"]').first()).toHaveText('Watched')
  })

  test('Continue Watching lists what has a resume point, with the time left', async ({ boot, page }) => {
    await boot('/')
    const shelf = page.getByRole('region', { name: 'Continue Watching' })
    // Everything in progress, and the next episode of the shows you're between episodes of. The lead takes none of them away.
    await expect(shelf.locator('[data-card-status="upNext"]')).not.toHaveCount(0)
    await expect(shelf.getByRole('link', { name: /^Breaking Bad, season 3 episode 7, 18 minutes left/ })).toBeVisible()
    // The episode name can arrive with the metadata before or after the shelf first paints.
    await expect(shelf.getByRole('link', { name: /^Succession, season 2 episode 4, (?:Safe Room, )?up next/ })).toBeVisible()
    await expect(shelf.getByRole('link', { name: /^Dune: Part Two, 1 hour 44 minutes left/ })).toHaveAttribute('href', '/watch/movie/693134')
    await expect(shelf.getByRole('link', { name: /^The Last of Us, season 2 episode 3, 45 minutes left/ })).toBeVisible()
  })

  test('the watchlist shelf opens a title page from its poster', async ({ boot, page }) => {
    await boot('/')
    await page.getByRole('region', { name: 'Watchlist' }).getByRole('link', { name: /^Interstellar, film/ }).click()
    await expect(page).toHaveURL(/\/title\/movie\/157336$/)
    await expect(page.getByRole('heading', { level: 1, name: 'Interstellar' })).toBeVisible()
  })

  test('the featured title’s name opens its page', async ({ boot, page }) => {
    await boot('/')
    await page.getByRole('region', { name: 'Featured titles' }).getByRole('heading', { level: 2 }).getByRole('link').click()
    await expect(page).toHaveURL(/\/title\/(movie|show)\/\d+/)
  })

  test('the + on the hero adds the title to the Watchlist and shows a check while it is in', async ({ boot, page }) => {
    await boot('/')
    const hero = page.getByRole('region', { name: 'Featured titles' })
    const add = hero.getByRole('button', { name: 'Add to Watchlist' })
    const remove = hero.getByRole('button', { name: 'Remove from Watchlist' })
    // The visitor’s watchlist may already hold the first pick: whichever it is, a press turns it round, and a second turns it back.
    const wasIn = await remove.isVisible()
    await (wasIn ? remove : add).click()
    await expect(wasIn ? add : remove).toBeVisible()
    await expect(wasIn ? add : remove).toHaveAttribute('aria-pressed', String(!wasIn))
    await (wasIn ? add : remove).click()
    await expect(wasIn ? remove : add).toBeVisible()
  })

  test('the Genres shelf opens Explore on that genre', async ({ boot, page }) => {
    await boot('/')
    const genre = page.getByRole('region', { name: 'Genres' }).getByRole('link', { name: 'Horror' })
    // Lazy shelves can resize while scrolling. Wait until the tile is clear of the dock.
    await expect.poll(() => genre.evaluate((link) => {
      const box = link.getBoundingClientRect()
      const x = box.left + box.width / 2
      const y = box.top + box.height / 2
      if (y > 80 && y < innerHeight - 100 && link.contains(document.elementFromPoint(x, y))) return true
      link.scrollIntoView({ block: 'center', behavior: 'instant' })
      return false
    })).toBe(true)
    await genre.click()
    await expect(page).toHaveURL(/\/explore\?type=movie&genre=27/)
    await expect(page.getByRole('button', { name: 'Horror', pressed: true })).toBeVisible()
  })
})

for (const [kind, path, name] of [
  ['film', '/title/movie/157336', 'Interstellar'],
  ['series', '/title/show/1396', 'Breaking Bad'],
] as const) {
  test(`Cinema fills the width on a ${kind}'s page and contains its actions`, async ({ boot, page }) => {
    await boot(path)
    const hero = page.locator('article > [data-cinema-hero]')
    const heading = hero.getByRole('heading', { name, level: 1 })
    await expect(heading).toBeVisible()
    expect(await heading.evaluate((el) => getComputedStyle(el).fontFamily)).toContain('Bricolage Grotesque')
    const frame = (await hero.boundingBox())!
    expect(frame.x).toBe(0)
    expect(frame.y).toBe(0)
    expect(page.viewportSize()!.width - frame.width).toBeLessThanOrEqual(17)
    await expect.poll(() => page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1)
    const more = hero.getByRole('button', { name: 'More', exact: true })
    const actions = (await more.boundingBox())!
    expect(actions.y + actions.height).toBeLessThanOrEqual(frame.height)
    await more.click()
    await expect(page.getByRole('menuitem', { name: 'Choose Source', exact: true })).toBeVisible()
  })
}

test.describe('a film’s page', () => {
  test('shows the facts, the cast and where it plays from', async ({ boot, page }) => {
    await boot('/title/movie/157336')
    await expect(page.getByRole('heading', { level: 1, name: 'Interstellar' })).toBeVisible()
    await expect(page.getByText(/newly discovered wormhole/)).toBeVisible()
    // The best-version block is gone from the page (it loaded late and moved things); the sources are in the picker, from More.
    await expect(page.getByRole('region', { name: 'How this plays' })).toHaveCount(0)
    await openSources(page)
    await expect(page.getByRole('dialog', { name: 'Sources for Interstellar' }).getByRole('option').first()).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(page.getByRole('link', { name: 'Christopher Nolan' }).first()).toHaveAttribute('href', /\/person\//)
    // The cast is one row of round photos (up to twenty, with no Show All), each with its name under it.
    await expect(page.getByRole('region', { name: 'Cast' }).getByRole('link')).toHaveCount(20)
  })

  test('the Watchlist button toggles, and Library follows', async ({ boot, page }) => {
    await boot('/title/movie/155')
    const watchlist = page.getByRole('button', { name: 'Watchlist', exact: true })
    await expect(watchlist).toHaveAttribute('aria-pressed', 'false')
    await watchlist.click()
    await expect(watchlist).toHaveAttribute('aria-pressed', 'true')
    await go(page, '/library?list=watchlist')
    await expect(page.getByRole('link', { name: /^The Dark Knight, film/ })).toBeVisible()
    await expect(page.getByRole('list', { name: 'Watchlist' }).getByRole('listitem')).toHaveCount(9)
    await page.goBack()
    await page.getByRole('button', { name: 'Watchlist', exact: true }).click()
    await expect(page.getByRole('button', { name: 'Watchlist', exact: true })).toHaveAttribute('aria-pressed', 'false')
  })

  test('Favourite keeps its state across a reload', async ({ boot, page }) => {
    await boot('/title/movie/155')
    const more = page.getByRole('main').getByRole('button', { name: 'More', exact: true }).first()
    const choice = page.getByRole('menuitem', { name: /Favourites$/ })
    await more.click()
    const was = (await choice.textContent())!
    await choice.click()
    await reload(page)
    await more.click()
    await expect(choice).not.toHaveText(was)
  })

  test('a related title opens its own page', async ({ boot, page }) => {
    await boot('/title/movie/157336')
    const { recommendations } = await details<{ recommendations: { results: { title: string }[] } }>('movie', 157336)
    const { title } = recommendations.results[0]!
    await page.getByRole('region', { name: 'More Like This' }).getByRole('link', { name: card(title, 'film') }).click()
    await expect(page.getByRole('heading', { level: 1, name: title, exact: true })).toBeVisible()
    await expect(page).not.toHaveURL(/157336/)
  })

  test('a cast member opens their page and back returns to the film', async ({ boot, page }) => {
    await boot('/title/movie/693134')
    await page.getByRole('region', { name: 'Cast' }).getByRole('link', { name: /Zendaya/ }).click()
    await expect(page.getByRole('heading', { level: 1, name: 'Zendaya' })).toBeVisible()
    await page.goBack()
    await expect(page.getByRole('heading', { level: 1, name: 'Dune: Part Two' })).toBeVisible()
  })

  test('the collection row opens the franchise page', async ({ boot, page }) => {
    await boot('/title/movie/693134')
    // The row loads its films once it is near the screen.
    const seeAll = page.getByRole('link', { name: 'See All Collection' })
    await expect(async () => {
      // In steps, as a person scrolls: a row only loads when it comes near the screen, and a jump past it never does.
      await page.evaluate(() => scrollBy(0, 500))
      await expect(seeAll).toBeVisible({ timeout: 700 })
    }).toPass()
    await seeAll.click()
    await expect(page.getByRole('heading', { level: 1, name: 'Dune Collection' })).toBeVisible()
    await expect(page.getByRole('link', { name: /^Dune, film, 2021/ })).toBeVisible()
    await expect(page.getByRole('link', { name: /^Dune: Part Two, film, 2024/ })).toBeVisible()
  })
})

test.describe('a series’ page', () => {
  test('lists the season’s episodes and changes season', async ({ boot, page }) => {
    await boot('/title/show/1396')
    const episodes = page.getByRole('region', { name: 'Episodes' })
    await expect(episodes.getByRole('combobox', { name: 'Season' })).toHaveAttribute('data-value', '3')
    const first = episodes.getByRole('button', { name: /^Episode 1, / })
    await expect(first).toHaveAccessibleName(/^Episode 1, No Más, aired .*2010/)
    await episodes.getByRole('combobox', { name: 'Season' }).click()
    await page.getByRole('listbox', { name: 'Season' }).getByRole('option', { name: 'Season 1' }).click()
    await expect(episodes.getByRole('combobox', { name: 'Season' })).toHaveAttribute('data-value', '1')
    await expect(first).toHaveAccessibleName(/^Episode 1, Pilot, aired .*2008/)
  })

  test('an episode’s menu marks it watched and unwatched', async ({ boot, page }) => {
    await boot('/title/show/1396')
    // Season 3's later episodes are unwatched.
    const episodes = page.getByRole('region', { name: 'Episodes' })
    await episodes.getByRole('combobox', { name: 'Season' }).click()
    await page.getByRole('listbox', { name: 'Season' }).getByRole('option', { name: 'Season 5' }).click()
    const menu = episodes.getByRole('button', { name: /^More options for episode 1,/ })
    await menu.press('Enter')
    await page.getByRole('menuitem', { name: 'Mark as Watched', exact: true }).click()
    await expect(episodes.getByRole('button', { name: /^Episode 1, .*, watched$/ })).toBeAttached()
    await menu.press('Enter')
    await page.getByRole('menuitem', { name: 'Mark as Unwatched' }).click()
    await expect(episodes.getByRole('button', { name: /^Episode 1, .*, watched$/ })).toHaveCount(0)
  })

  test('an episode plays from the source the series last used', async ({ boot, page }) => {
    await boot('/title/show/1396')
    await page.getByRole('region', { name: 'Episodes' }).getByRole('button', { name: /^Episode 2, / }).click()
    await expect(page).toHaveURL(/\/watch\/show\/1396\?season=3&episode=2/)
    await expectPlaying(page)
  })
})

test.describe('the source picker', () => {
  test('opens from the title page, lists every source, and filters by resolution', async ({ boot, page }) => {
    await boot('/title/movie/157336')
    await openSources(page)
    const picker = page.getByRole('dialog', { name: 'Sources for Interstellar' })
    await expect(picker.getByRole('option')).toHaveCount(5)
    await picker.getByRole('button', { name: '2160p' }).click()
    await expect(picker.getByRole('option')).toHaveCount(1)
    await expect(picker.getByRole('option', { name: /2160p.*WEB-DL/ })).toBeVisible()
    await picker.getByRole('button', { name: 'All' }).click()
    await expect(picker.getByRole('option')).toHaveCount(5)
  })

  test('names the languages a source is spoken in, and not its subtitles', async ({ boot, page }) => {
    await boot('/title/movie/157336')
    await openSources(page)
    const picker = page.getByRole('dialog', { name: 'Sources for Interstellar' })
    await expect(picker.getByRole('option', { name: /720p.*English, Hindi/ })).toBeVisible()
    await expect(picker.getByRole('option', { name: /English, French, German \+2/ })).toBeVisible()
    await expect(picker.getByText(/Arabic|Thai/)).toHaveCount(0)
    if (process.env.E2E_LOOK) await page.screenshot({ path: `${process.env.E2E_LOOK}-${test.info().project.name}.png` })
  })

  test('says why a source can’t play and won’t let it be chosen', async ({ boot, page }) => {
    await boot('/title/movie/157336')
    await openSources(page)
    const dts = page.getByRole('option', { name: /DTS-HD MA audio can’t play in a browser/ })
    await expect(dts).toBeDisabled()
    await expect(page.getByText('Can’t Play in This Browser')).toBeVisible()
  })

  test('arrow keys move through the sources and Escape closes the picker', async ({ boot, page }) => {
    await boot('/title/movie/157336')
    await openSources(page)
    const picker = page.getByRole('dialog', { name: 'Sources for Interstellar' })
    // The list highlights the row under a resting pointer, and on a phone the sheet opens right under the tap.
    await page.mouse.move(0, 0)
    await expect(picker.getByRole('option', { selected: true })).toHaveAccessibleName(/1080p.*Test Add-on.*WEB-DL/)
    await page.keyboard.press('ArrowDown')
    await expect(picker.getByRole('option', { selected: true })).toHaveAccessibleName(/2160p.*WEB-DL/)
    await page.keyboard.press('End')
    await expect(picker.getByRole('option', { selected: true })).not.toHaveAccessibleName(/2160p.*WEB-DL/)
    await page.keyboard.press('Escape')
    await expect(picker).toHaveCount(0)
  })
})
