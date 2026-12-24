import { test, expect } from '../fixtures'
import { audioChoices, expectHeard, offer, pickAndPlay } from './harness'

/* A dub or a commentary can stop before the film does. A browser plays only where it has both the picture and the sound, so a
   sound track with nothing more to give would hold the picture still until the whole film had been read. */

const now = () => document.querySelector('video')!.currentTime

test('a film goes on when its sound stops early', async ({ boot, page }) => {
  await page.addInitScript(() => {
    // Keep the short clip open like a full-length film: at its end the browser plays whatever there is.
    const Reader = window.Worker
    window.Worker = class extends Reader {
      constructor(url: string | URL, options?: WorkerOptions) {
        super(url, options)
        this.addEventListener('message', (event) => {
          if (event.data?.type === 'done') event.stopImmediatePropagation()
        })
      }
    }
  })
  await offer(page, [{ release: 'Matrix.480p.WEB-DL.AAC.H264.mkv', file: 'r-mkv-short-sound.mkv' }])
  await pickAndPlay(page, boot)
  await expect.poll(() => page.evaluate(now), { timeout: 25_000, message: 'past the end of the sound' }).toBeGreaterThan(9)
  await page.evaluate(() => void (document.querySelector('video')!.currentTime = 40))
  await expect.poll(() => page.evaluate(now), { timeout: 15_000, message: 'after a jump to where there was never any' }).toBeGreaterThan(43)
})

test('a commentary that has already ended can be chosen, and left again', async ({ boot, page }) => {
  test.setTimeout(90_000)
  await offer(page, [{ release: 'Matrix.480p.WEB-DL.AAC.H264.mkv', file: 'r-mkv-short-commentary.mkv' }])
  await pickAndPlay(page, boot)
  await expect.poll(() => page.evaluate(now), { timeout: 15_000 }).toBeGreaterThan(1)
  await page.evaluate(() => void (document.querySelector('video')!.currentTime = 60))
  await expectHeard(page, 440)
  await (await audioChoices(page)).nth(1).click()
  const chosen = await page.evaluate(now)
  await expect.poll(() => page.evaluate(now), { timeout: 20_000, message: 'the film goes on without the commentary' }).toBeGreaterThan(chosen + 5)
  await (await audioChoices(page)).nth(0).click()
  await expectHeard(page, 440, 'the film’s own sound is back')
})
