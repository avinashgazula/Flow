/** Keep the viewer's destination until a replacement actually plays there.
 *  The media element can emit zero after loadedmetadata and before its first seek. */
export class SwitchPosition {
  private target?: number
  private early?: number
  private startsOver = false
  private generation = 0

  get pending() { return this.target }
  get attempt() { return this.generation }

  begin(position: number) {
    this.generation++
    this.early = undefined
    this.startsOver = false
    if (this.target === undefined && Number.isFinite(position) && position > 0) this.target = position
    return this.target ?? position
  }

  incompatible() { this.startsOver = true }

  seek(position: number) {
    if (this.target === undefined || !Number.isFinite(position)) return
    this.target = position
    this.early = undefined
    this.startsOver = false
  }

  accept(seconds: number, attempt: number): boolean {
    if (attempt !== this.generation || !Number.isFinite(seconds) || seconds < 0) return false
    if (this.target !== undefined && !this.startsOver && seconds < this.target - Math.min(15, this.target / 2)) {
      // Some sources ignore the seek. Two seconds of moving media establish a real clock.
      if (this.early === undefined || seconds < this.early) this.early = seconds
      if (seconds - this.early < 2) return false
    }
    this.target = undefined
    return true
  }
}

/** Whether a stream that says it is over stopped well before its length (the apps' PlayerProgress.wasCutShort). How much may be
 *  missing goes by the length: half a minute of a film is its last credits, and most of a short clip. */
export function cutShort(position: number, duration: number): boolean {
  if (!Number.isFinite(duration) || duration <= 0) return false
  if (!Number.isFinite(position)) return true
  return position < duration - Math.min(Math.max(30, duration * 0.02), Math.max(2, duration * 0.1))
}
