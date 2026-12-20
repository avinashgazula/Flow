import { expect, it } from 'vitest'
import { PlayerController } from './controller'
import type { Engine } from './engine'

function engine(prefix: string) {
  const track = (language: string) => ({ id: prefix + language, language, label: language })
  return {
    audio: () => ({ tracks: [track('en'), track('fr')], selected: prefix + 'en' }),
    subtitles: () => [track('en'), track('es')],
    selectAudio: async () => {},
    selectSubtitle: async () => null,
  } as unknown as Engine
}

it('keeps manual languages and Off across new track IDs without persistent title choices', async () => {
  const player = new PlayerController()
  player.setEngine(engine('a'), null)
  await player.selectAudio('afr')
  await player.selectSubtitle('in:aes')
  player.setEngine(null, null)
  player.setEngine(engine('b'), null)
  await Promise.resolve()
  expect(player.get()).toMatchObject({ audioId: 'bfr', subtitleId: 'in:bes' })
  await player.selectSubtitle(null)
  player.setEngine(engine('c'), null)
  await Promise.resolve()
  expect(player.get()).toMatchObject({ audioId: 'cfr', subtitleId: null })
})
