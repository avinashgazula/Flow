import { describe, expect, it } from 'vitest'
import { SeekLanding } from './seekLanding'

const at = (time: number, seeking = false, rate = 1) => ({ time, seeking, rate })

describe('a jump that the browser lost', () => {
  it('is asked for again when the clock goes on from where it was', () => {
    const landing = new SeekLanding()
    landing.begin(50, 60, 0)
    expect(landing.look(at(50, true), 20)).toBeNull()
    expect(landing.look(at(60.2), 200)).toBe(50)
    expect(landing.look(at(50.1), 400)).toBeNull()
  })

  it('is also caught after it seemed to have landed', () => {
    const landing = new SeekLanding()
    landing.begin(50, 60, 0)
    expect(landing.look(at(50), 100)).toBeNull()
    expect(landing.look(at(60.4), 500)).toBe(50)
  })

  it('is given up after two more tries', () => {
    const landing = new SeekLanding()
    landing.begin(50, 60, 0)
    expect(landing.look(at(60), 100)).toBe(50)
    expect(landing.look(at(60), 200)).toBe(50)
    expect(landing.look(at(60), 300)).toBeNull()
    expect(landing.look(at(60), 400)).toBeNull()
  })

  it('is left alone when it landed, landed elsewhere, or was long ago', () => {
    const landing = new SeekLanding()
    landing.begin(50, 60, 0)
    expect(landing.look(at(51), 1000)).toBeNull()
    expect(landing.look(at(40), 1500)).toBeNull()
    // Ten seconds of film later it is at 60 again by itself.
    expect(landing.look(at(60), 10_000)).toBeNull()
  })

  it('knows a fast film from a lost jump', () => {
    const landing = new SeekLanding()
    landing.begin(50, 58, 0)
    expect(landing.look(at(55.5, false, 2), 2900)).toBeNull()
  })

  it('does nothing for a nudge, or once forgotten', () => {
    const landing = new SeekLanding()
    landing.begin(58, 60, 0)
    expect(landing.look(at(60), 100)).toBeNull()
    landing.begin(20, 60, 0)
    landing.forget()
    expect(landing.look(at(60), 100)).toBeNull()
  })
})
