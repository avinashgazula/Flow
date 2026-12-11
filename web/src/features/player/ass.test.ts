import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { assSupported, startAss } from './ass'

const fakeInstance = {
  ready: Promise.resolve(),
  timeOffset: 0,
  destroy: vi.fn(async () => {}),
}

vi.mock('jassub', () => ({
  default: vi.fn(function JassubMock(this: typeof fakeInstance, opts: { timeOffset?: number }) {
    fakeInstance.timeOffset = opts.timeOffset ?? 0
    Object.assign(this, fakeInstance)
    return fakeInstance
  }),
}))

describe('ass support and lifecycle', () => {
  beforeEach(() => {
    fakeInstance.ready = Promise.resolve()
    fakeInstance.timeOffset = 0
    fakeInstance.destroy.mockClear()
    vi.stubGlobal('Worker', function WorkerStub() {})
    vi.stubGlobal('WebAssembly', {})
    vi.stubGlobal('OffscreenCanvas', function CanvasStub() {})
    vi.stubGlobal('HTMLVideoElement', { prototype: { requestVideoFrameCallback: () => 0 } })
  })

  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('detects when required browser primitives exist', () => {
    expect(assSupported()).toBe(true)
    vi.stubGlobal('OffscreenCanvas', undefined)
    expect(assSupported()).toBe(false)
  })

  it('throws cleanly when ASS is unsupported', async () => {
    vi.stubGlobal('Worker', undefined)
    await expect(startAss({} as HTMLVideoElement, '[Script Info]')).rejects.toThrow('This browser can’t draw ASS styling.')
  })

  it('starts JASSUB, negates delay for timeOffset, and cleans up on destroy', async () => {
    const handle = await startAss({} as HTMLVideoElement, '[Script Info]', 1.5)
    expect(fakeInstance.timeOffset).toBe(-1.5)
    handle.setDelay(-0.75)
    expect(fakeInstance.timeOffset).toBe(0.75)
    handle.destroy()
    expect(fakeInstance.destroy).toHaveBeenCalledTimes(1)
  })

  it('destroys JASSUB if ready rejects', async () => {
    fakeInstance.ready = Promise.reject(new Error('wasm failed'))
    await expect(startAss({} as HTMLVideoElement, '[Script Info]')).rejects.toThrow('wasm failed')
    expect(fakeInstance.destroy).toHaveBeenCalledTimes(1)
  })
})
