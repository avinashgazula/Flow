import { describe, expect, it } from 'vitest'
import { bend, edge, lensFor, lensPixels } from './glassLens'

describe('the Liquid Glass lens', () => {
  it('bends most at the rim and not at all past the bezel', () => {
    expect(bend(0, 12)).toBe(1)
    expect(bend(1, 12)).toBeGreaterThan(bend(4, 12))
    expect(bend(4, 12)).toBeGreaterThan(bend(8, 12))
    expect(bend(12, 12)).toBe(0)
    expect(bend(30, 12)).toBe(0)
  })

  it('measures in from the nearest edge, pointing outwards', () => {
    // A 100 × 40 capsule: the middle of the top edge, the middle of the left cap, and the centre.
    expect(edge(50, 0, 100, 40, 20)).toMatchObject({ inside: 0, nx: 0, ny: -1 })
    const left = edge(0, 20, 100, 40, 20)
    expect(left.inside).toBeCloseTo(0)
    expect(left.nx).toBeCloseTo(-1)
    expect(edge(50, 20, 100, 40, 20).inside).toBe(20)
  })

  it('keeps the bezel inside the corner, and the bend no deeper than the bezel', () => {
    const capsule = lensFor(400, 54, 27)
    expect(capsule.radius).toBe(27)
    expect(capsule.bezel).toBeLessThanOrEqual(22)
    expect(capsule.depth).toBeLessThanOrEqual(capsule.bezel)
    expect(lensFor(40, 20, 999).radius).toBe(10)
  })

  it('leaves the middle untouched and pulls the rim from outside the shape', () => {
    const shape = lensFor(120, 40, 20)
    const { data, width, height } = lensPixels(shape)
    expect([width, height]).toEqual([120, 40])
    const at = (x: number, y: number) => Array.from(data.slice((y * width + x) * 4, (y * width + x) * 4 + 4))
    // The centre samples itself.
    expect(at(60, 20)).toEqual([128, 128, 128, 255])
    // The top edge samples upwards (green below 128), the left cap leftwards (red below 128).
    expect(at(60, 0)[1]).toBeLessThan(100)
    expect(at(0, 20)[0]).toBeLessThan(100)
    // The bottom edge samples downwards.
    expect(at(60, 39)[1]).toBeGreaterThan(156)
  })
})
