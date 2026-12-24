import { describe, expect, it } from 'vitest'
import { openingFact, openingFacts, openingLit, openingPictures } from './openingWait'

describe('a long wait for a film', () => {
  it('keeps lighting the logo, and only lights all of it when the film is there', () => {
    let last = 0
    for (let second = 1; second <= 30; second++) {
      const now = openingLit(0.1, second)
      expect(now).toBeGreaterThan(last)
      last = now
    }
    expect(last).toBeLessThan(0.96)
    expect(openingLit(0.7, 1)).toBe(0.7)
    expect(openingLit(0.99, 1)).toBe(0.96)
    expect(openingLit(1, 0)).toBe(1)
  })

  it('gives facts their turn after the first seconds, and keeps the last', () => {
    expect([3.9, 4, 8.9, 9, 14, 60].map((s) => openingFact(s, 3))).toEqual([undefined, 0, 0, 1, 2, 2])
    expect(openingFact(60, 0)).toBeUndefined()
  })

  it('has the tagline, the cast and who made it', () => {
    const person = (id: number, name: string, role = '') => ({ id, name, role })
    expect(
      openingFacts({ tagline: ' Look up. ', cast: ['Ann', 'Ben', 'Cy', 'Di'].map((n, i) => person(i, n)), crew: [person(8, 'Eve', 'Director'), person(9, 'Fay', 'Writer')] }),
    ).toEqual(['Look up.', 'With Ann, Ben and Cy', 'Directed by Eve'])
    expect(openingFacts({ cast: [], crew: [] })).toEqual([])
    expect(openingFacts(undefined)).toEqual([])
  })

  it('follows the artwork with other pictures and comes back to it', () => {
    expect(openingPictures({ stills: ['/a.jpg', '/own.jpg', '/b.jpg'] }, '/own.jpg')).toEqual(['/a.jpg', '/b.jpg', '/own.jpg'])
    expect(openingPictures({ stills: ['/a.jpg'], backdrop: '/own.jpg' }, undefined)).toEqual(['/a.jpg', '/own.jpg'])
    expect(openingPictures({ stills: ['/own.jpg'] }, '/own.jpg')).toEqual([])
    expect(openingPictures(undefined, '/own.jpg')).toEqual([])
  })
})
