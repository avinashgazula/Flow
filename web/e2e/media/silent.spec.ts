import { expectPlaying } from '../helpers'
import { test, expect } from '../fixtures'
import { offer, startPlaying } from './harness'

/* A host that takes the request and never answers. Nothing fails, so nothing used to move on: the opening screen stayed up until
   the viewer gave up. */

const offers = [
  { release: 'Matrix.1080p.WEB-DL.H264.AAC.mkv', file: 'r-mkv-h264-aac-ac3-dts.mkv', path: 'play/silent', silent: true },
  { release: 'Matrix.720p.WEB-DL.H264.AAC.mkv', file: 'r-mkv-h264-aac-ac3-dts.mkv', path: 'play/answers' },
]

test('a source that never answers gives way to the next one', async ({ boot, page }) => {
  test.setTimeout(90_000)
  const { hits } = await offer(page, offers, { triesNext: true })
  await (await startPlaying(page, boot, 2)).filter({ hasText: '1080p' }).click()
  await expect(page.getByText('This is taking longer than usual.')).toBeVisible({ timeout: 18_000 })
  await expect.poll(() => hits.some((hit) => hit.includes('/play/answers')), { timeout: 15_000 }).toBe(true)
  await expectPlaying(page)
})

test('it stays when trying the next source is turned off', async ({ boot, page }) => {
  test.setTimeout(90_000)
  const { hits } = await offer(page, offers)
  await (await startPlaying(page, boot, 2)).filter({ hasText: '1080p' }).click()
  await expect(page.getByRole('button', { name: 'Try Another Source' })).toBeVisible({ timeout: 18_000 })
  await page.waitForTimeout(8000)
  expect(hits.some((hit) => hit.includes('/play/answers'))).toBe(false)
})
