import { afterEach, describe, expect, it, vi } from 'vitest'
import { settingsStore } from './store/settings'
import { watchPalette } from './palette'

/** A page with just what the palette touches: <html>'s attributes, the address-bar meta and the paper CSS resolves. */
function page(paper: string) {
  const meta = { content: '', setAttribute(_: string, v: string) { this.content = v } }
  const dataset: Record<string, string> = {}
  vi.stubGlobal('document', { documentElement: { dataset }, querySelector: () => meta })
  vi.stubGlobal('getComputedStyle', () => ({ getPropertyValue: () => ` ${paper} ` }))
  return { meta, dataset }
}

afterEach(() => {
  // Back to the default while the page still exists: earlier tests' watchers are still subscribed.
  settingsStore.set({ themeChoice: 'matinee' })
  vi.unstubAllGlobals()
})

describe('watchPalette', () => {
  it('puts the saved theme on <html> at start and leaves the address bar to index.html', () => {
    const { meta, dataset } = page('#ffffff')
    settingsStore.set({ themeChoice: 'pistachio' })
    watchPalette()
    expect(dataset.palette).toBe('pistachio')
    expect(meta.content).toBe('#ffffff')
  })

  it('follows a change at once, and the address bar takes the new paper', () => {
    const { meta, dataset } = page('#f5f8ff')
    watchPalette()
    expect(dataset.palette).toBe('matinee')
    meta.content = ''
    settingsStore.set({ themeChoice: 'driveIn' })
    expect(dataset.palette).toBe('driveIn')
    expect(meta.content).toBe('#f5f8ff')
  })

  it('reads a theme it does not know as the default', () => {
    const { dataset } = page('#ffffff')
    settingsStore.set({ themeChoice: 'openingNight' as never })
    watchPalette()
    expect(dataset.palette).toBe('blackLeather')
  })
})
