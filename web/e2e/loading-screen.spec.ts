import { test, expect } from './fixtures'
import { openSources } from './helpers'

/* The screen between Play and the film, held open by a stream that never answers: nothing on it stands still. */

test('a long wait goes through the film’s pictures while its logo lights up', async ({ boot, page }) => {
  await page.route(/\.m3u8/, () => new Promise(() => undefined))
  await boot('/title/movie/157336')
  await openSources(page)
  await page.getByRole('option', { name: /1080p.*WEB-DL/ }).click()

  const loading = page.getByRole('progressbar', { name: 'Loading', exact: true })
  const lit = async () => Number(await loading.getAttribute('aria-valuenow'))
  await expect(loading).toBeAttached()
  await expect(page.getByRole('heading', { name: 'Interstellar' })).toBeVisible()
  const first = await lit()
  await expect.poll(lit, { message: 'the logo goes on lighting up' }).toBeGreaterThan(first + 10)
  expect(await lit()).toBeLessThan(97)

  const picture = page.locator('[data-side] > img').last()
  await expect(picture).toBeVisible()
  const before = await picture.getAttribute('src')
  await expect.poll(() => picture.getAttribute('src'), { message: 'another picture takes over' }).not.toBe(before)
  await expect(page.getByText('Mankind was born on Earth.')).toBeVisible()

  await page.getByRole('button', { name: 'Close Player', exact: true }).click()
  await expect(page).toHaveURL(/\/title\/movie\/157336/)
})
