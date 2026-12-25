import { expect, it } from 'vitest'
import { PlayerController } from './controller'
import type { Engine } from './engine'

/** Safari's player as far as this goes: a mode it announces, and subtitles it draws only when they are "showing". */
async function safari() {
  const player = new PlayerController()
  const video = Object.assign(new EventTarget(), { webkitPresentationMode: 'inline' })
  const track = { mode: 'disabled' } as TextTrack
  const other = { mode: 'disabled' } as TextTrack
  player.video = video as unknown as HTMLVideoElement
  player.setEngine(
    {
      audio: () => ({ tracks: [], selected: '' }),
      subtitles: () => ['en', 'es'].map((id) => ({ id, language: id, label: id })),
      selectSubtitle: async (id: string | null) => (id === 'en' ? track : id === 'es' ? other : null),
    } as unknown as Engine,
    null,
  )
  const show = (mode: string) => {
    video.webkitPresentationMode = mode
    ;(player as unknown as { handOverSubtitles(): void }).handOverSubtitles()
  }
  await player.selectSubtitle('in:en')
  return { player, track, other, show }
}

it('lets the system draw the subtitles in the small window, and takes them back', async () => {
  const { player, track, show } = await safari()
  expect(track.mode).toBe('hidden')
  show('picture-in-picture')
  expect(track.mode).toBe('showing')
  expect(player.get().systemDraws).toBe(true)
  show('inline')
  expect(track.mode).toBe('hidden')
  expect(player.get().systemDraws).toBe(false)
})

it('shows a subtitle chosen, or a new source’s, while the window is open', async () => {
  const { player, other, show } = await safari()
  show('fullscreen')
  await player.selectSubtitle('in:es')
  expect(other.mode).toBe('showing')
  await player.selectSubtitle(null)
  show('inline')
  expect(player.get()).toMatchObject({ subtitleId: null, systemDraws: false })
})
