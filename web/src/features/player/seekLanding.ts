/* Safari sometimes drops a jump back: the clock goes to the new place and, a moment later, on from the old one. Nothing says so,
   and the viewer has to press again. This remembers where they asked to be and says when to ask once more. */

/** Seconds a jump may land from where it was asked for: a film's own gaps, and a clock that is already running. */
const NEAR = 3
/** Long enough for a snap back to show, and too short for a real one of the viewer's own to be mistaken for it. */
const WATCHED_MS = 4000
const TRIES = 2

export class SeekLanding {
  private wanted: { target: number; from: number; at: number; tries: number } | null = null

  /** The viewer asked for `target`, from `from`. */
  begin(target: number, from: number, now: number) {
    // A nudge smaller than the tolerance can't be told from having stayed.
    this.wanted = Math.abs(target - from) > NEAR * 1.5 ? { target, from, at: now, tries: 0 } : null
  }

  forget() {
    this.wanted = null
  }

  /** What the clock says now. The place to ask for again, when the jump was lost; null when there is nothing to do. */
  look(clock: { time: number; seeking: boolean; rate: number }, now: number): number | null {
    const wanted = this.wanted
    if (!wanted || clock.seeking || !Number.isFinite(clock.time)) return null
    const passed = Math.max(0, now - wanted.at) / 1000
    if (passed * 1000 > WATCHED_MS) return this.done()
    const run = passed * Math.max(1, clock.rate)
    // Only back where it came from counts as lost. Anywhere else the film had its reasons (its end, or where its data begins).
    const stayed = clock.time >= wanted.from - NEAR / 2 && clock.time <= wanted.from + run + NEAR / 2
    const landed = clock.time >= wanted.target - NEAR && clock.time <= wanted.target + run + NEAR
    if (landed || !stayed) return null
    if (wanted.tries >= TRIES) return this.done()
    wanted.tries += 1
    wanted.at = now
    return wanted.target
  }

  private done() {
    this.wanted = null
    return null
  }
}
