import { expect, it } from 'vitest'
import { installerTag } from '../scripts/downloads'

it('selects a published beta with both installers, ignoring drafts and incomplete uploads', () => {
  const assets = ['Marquee-macOS.zip', 'Marquee-tvOS.ipa'].map(name => ({ name, state: 'uploaded' }))
  const release = { tag_name: 'v1.0.0-beta.45', assets }
  const invalid = [{ ...release, draft: true }, { ...release, tag_name: 'bad/tag' }, { ...release, assets: assets.slice(1) }]
  expect(installerTag(invalid)).toBeUndefined()
  expect(installerTag([...invalid, release])).toBe(release.tag_name)
})
