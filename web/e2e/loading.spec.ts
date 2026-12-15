import { expect, test } from './fixtures'

// Only hold the destination chunk. An intercepted request never races a fixed delay.
for (const reducedMotion of ['no-preference', 'reduce'] as const) {
  test(`a cold tab has a noninteractive loading state (${reducedMotion})`, async ({ boot, page }) => {
    await page.emulateMedia({ reducedMotion })
    let release!: () => void
    const gate = new Promise<void>((resolve) => { release = resolve })
    await page.route(/\/assets\/explore-[^/]+\.js$/, async (route) => {
      await gate
      await route.continue()
    })
    try {
      await boot('/')
      await expect(page.getByRole('region', { name: 'Featured titles' })).toBeVisible()
      await page.getByRole('link', { name: 'Explore', exact: true }).first().click()
      const placeholder = page.locator('[data-tab-loading="explore"]')
      await expect(placeholder).toBeVisible()
      await expect(placeholder).toContainText('Loading Explore')
      await expect(placeholder.locator('button, a, input, [tabindex]')).toHaveCount(0)
      const pulses = await placeholder.evaluate((el) => el.getAnimations({ subtree: true })
        .filter((animation) => animation instanceof CSSAnimation && animation.animationName === 'loading-pulse').length)
      expect(pulses).toBe(reducedMotion === 'reduce' ? 0 : 1)
    } finally {
      release()
    }
    await expect(page.getByRole('list', { name: 'Movies' }).getByRole('link').first()).toBeVisible()
    await expect(page.locator('[data-tab-loading]')).toHaveCount(0)
  })
}

test('late poster artwork keeps its size and a broken image shows its title', async ({ page, boot }) => {
  let release!: () => void
  const gate = new Promise<void>((resolve) => { release = resolve })
  await page.route('https://image.tmdb.org/**', async (route) => {
    await gate
    await route.fulfill({ contentType: 'image/png', body: 'not a PNG' })
  })
  const image = page.getByRole('list', { name: 'Movies' }).locator('img').first()
  let before
  try {
    await boot('/explore')
    await expect(image).toBeAttached()
    before = await image.boundingBox()
    expect(before?.width).toBeGreaterThan(0)
  } finally {
    release()
  }
  await expect(image).toHaveAttribute('data-failed', '')
  await expect(image.locator('xpath=following-sibling::span[1]')).toBeVisible()
  const after = await image.boundingBox()
  expect(after?.width).toBe(before?.width)
  expect(after?.height).toBe(before?.height)
})
