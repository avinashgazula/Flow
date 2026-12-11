import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { BitmapPreview, DEFAULT_ASPECT, TilePreview, canPreviewWithVideo } from './preview'
import type { RemuxSession } from '../../lib/remux'
import type { Trickplay } from '../../lib/sources'

describe('canPreviewWithVideo & DEFAULT_ASPECT', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('defaults aspect ratio to 16:9', () => {
    expect(DEFAULT_ASPECT).toBeCloseTo(16 / 9)
  })

  it('returns false on data-saver connections or narrow touch phones', () => {
    vi.stubGlobal('navigator', { connection: { saveData: true } })
    expect(canPreviewWithVideo()).toBe(false)

    vi.stubGlobal('navigator', { connection: { saveData: false } })
    vi.stubGlobal('matchMedia', () => ({ matches: true }))
    vi.stubGlobal('screen', { width: 390, height: 844 })
    expect(canPreviewWithVideo()).toBe(false)

    vi.stubGlobal('matchMedia', () => ({ matches: false }))
    expect(canPreviewWithVideo()).toBe(true)
  })
})

describe('BitmapPreview', () => {
  const ctx = { drawImage: vi.fn() }
  const canvas = {
    width: 0,
    height: 0,
    getContext: vi.fn(() => ctx),
  }

  beforeEach(() => {
    ctx.drawImage.mockClear()
    canvas.width = 0
    canvas.height = 0
    vi.stubGlobal('document', { createElement: () => canvas })
    vi.stubGlobal('window', globalThis)
  })

  afterEach(() => vi.unstubAllGlobals())

  it('draws decoded keyframes onto its canvas and reports readiness', async () => {
    const close = vi.fn()
    const session = {
      thumbnailsSupported: true,
      thumbnail: vi.fn(async () => ({ bitmap: { width: 640, height: 360, close } })),
    } as unknown as RemuxSession

    const states: string[] = []
    const host = { replaceChildren: vi.fn() } as unknown as HTMLElement
    const preview = new BitmapPreview(session, 16 / 9)
    preview.attach(host, (s) => states.push(s))
    preview.show(12)
    await Promise.resolve()
    await Promise.resolve()

    expect(states[0]).toBe('loading')
    expect(states[states.length - 1]).toBe('ready')
    expect(ctx.drawImage).toHaveBeenCalledTimes(1)
    expect(close).toHaveBeenCalledTimes(1)
    preview.idle()
    preview.destroy()
  })

  it('reports none when thumbnails are unsupported', () => {
    const session = { thumbnailsSupported: false } as unknown as RemuxSession
    const host = { replaceChildren: vi.fn() } as unknown as HTMLElement
    const reports: string[] = []
    const preview = new BitmapPreview(session)
    preview.attach(host, (s) => reports.push(s))
    preview.show(5)
    expect(reports).toEqual(['loading', 'none'])
  })
})

describe('TilePreview', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('positions loaded trickplay tile cells and handles errors', () => {
    const box = {
      style: { backgroundRepeat: '', backgroundImage: '', backgroundSize: '', backgroundPosition: '' },
      clientWidth: 320,
      remove: vi.fn(),
    }
    const host = { replaceChildren: vi.fn() } as unknown as HTMLElement
    const images: { onload?: () => void; onerror?: () => void; src: string; naturalWidth: number; naturalHeight: number }[] = []

    vi.stubGlobal('document', { createElement: () => box })
    vi.stubGlobal(
      'Image',
      vi.fn(function ImgStub() {
        const img = { src: '', naturalWidth: 640, naturalHeight: 360 }
        images.push(img)
        return img
      }),
    )

    const tiles: Trickplay = { url: 'https://cdn.example/tile_{n}.jpg', width: 320, height: 180, columns: 2, rows: 2, interval: 10_000, count: 10 }
    const states: string[] = []
    const preview = new TilePreview(tiles)
    preview.attach(host, (s) => states.push(s))
    preview.show(15)
    expect(images[0]!.src).toBe('https://cdn.example/tile_0.jpg')
    images[0]!.onload?.()
    expect(states[states.length - 1]).toBe('ready')
    expect(box.style.backgroundImage).toContain('tile_0.jpg')
    // Cached hit path
    preview.show(5)
    expect(states.filter((s) => s === 'ready')).toHaveLength(2)
    // Error path on next tile
    preview.show(45)
    images[1]!.onerror?.()
    expect(states[states.length - 1]).toBe('none')
    preview.idle()
    preview.destroy()
    expect(box.remove).toHaveBeenCalledTimes(1)
  })
})
