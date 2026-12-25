import { test, expect } from '../fixtures'
import { wake } from '../helpers'
import { offer, pickAndPlay, startPlaying } from './harness'

/* A browser can say it plays a format in MediaSource and then refuse the data (Firefox with FLAC or MP3 in MP4: "Media resource
   could not be decoded"). Whatever the engine wrote, the viewer must end on the player's message with a way out. */

test('a browser that refuses the sound the engine hands it ends in the message, with a way to another source', async ({ boot, page }) => {
  await page.addInitScript(() => {
    const add = MediaSource.prototype.addSourceBuffer
    MediaSource.prototype.addSourceBuffer = function (mime: string) {
      const buffer = add.call(this, mime)
      // FLAC where the browser lists it, and Dolby Digital as it is in Safari on a Mac: whichever it is, it is refused.
      if (mime.startsWith('audio/')) {
        buffer.appendBuffer = () => {
          throw new DOMException('The buffer refused the data.', 'EncodingError')
        }
      }
      return buffer
    }
  })
  await offer(page, [{ release: 'Matrix.avi', file: 'u-avi-h264-mp3-ac3.avi' }])
  const row = (await startPlaying(page, boot)).first()
  await row.click()
  const alert = page.getByRole('alertdialog')
  await expect(alert).toBeVisible({ timeout: 40_000 })
  await expect(alert.locator('#player-error-message')).toContainText(/Try another source/)
  // Where the picture had already begun when the sound was refused, the button says what it does then: choose from the list.
  await expect(alert.getByRole('button', { name: /^(Try Another Source|Choose Source)$/ })).toBeVisible()
})

test('clicking back into discarded frames restarts the picture and clock', async ({ boot, page }) => {
  await page.addInitScript(() => {
    // Keep the short fixture open like a full-length film. EOF would take a different seek path.
    const Reader = window.Worker
    window.Worker = class extends Reader {
      constructor(url: string | URL, options?: WorkerOptions) {
        super(url, options)
        this.addEventListener('message', (event) => {
          if (event.data?.type === 'done') event.stopImmediatePropagation()
        })
      }
    }
    const buffers: SourceBuffer[] = []
    const source = (window as Window & { ManagedMediaSource?: typeof MediaSource }).ManagedMediaSource ?? MediaSource
    const add = source.prototype.addSourceBuffer
    source.prototype.addSourceBuffer = function (mime: string) {
      const buffer = add.call(this, mime)
      buffers.push(buffer)
      return buffer
    }
    Object.assign(window, {
      async trimPlayed() {
        if (!buffers.length || buffers.some((b) => b.updating || !b.buffered.length || b.buffered.end(0) < 12)) return false
        await Promise.all(buffers.map((b) => new Promise<void>((resolve) => {
          b.addEventListener('updateend', () => resolve(), { once: true })
          b.remove(0, 5)
        })))
        return true
      },
    })
  })
  await offer(page, [{ release: 'Matrix.480p.WEB-DL.AAC.H264.mkv', file: 'r-mkv-h264-aac.mkv' }])
  await pickAndPlay(page, boot)
  const video = page.locator('video').first()
  await page.keyboard.press('5')
  await expect.poll(() => video.evaluate((v: HTMLVideoElement) => !v.seeking && v.currentTime >= 9)).toBe(true)
  await expect.poll(() => page.evaluate(() => (window as unknown as { trimPlayed(): Promise<boolean> }).trimPlayed())).toBe(true)
  expect(await video.evaluate((v: HTMLVideoElement) => v.buffered.start(0))).toBeGreaterThan(4)
  await wake(page)
  const rail = page.getByRole('slider', { name: 'Playback position' })
  const box = (await rail.boundingBox())!
  await page.mouse.click(box.x + box.width * 0.1, box.y + box.height / 2)
  await expect.poll(() => video.evaluate((v: HTMLVideoElement) => !v.seeking && !v.paused && v.currentTime < 5 && v.readyState >= 2)).toBe(true)
  const landed = await video.evaluate((v: HTMLVideoElement) => v.currentTime)
  await expect.poll(() => video.evaluate((v: HTMLVideoElement) => v.currentTime)).toBeGreaterThan(landed + 0.5)
})
