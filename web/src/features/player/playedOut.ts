/** Calls `then` once the film has played everything the browser holds, for a source that has nothing more to give: what is
 *  already here is still worth watching, and after it the picture would only stand still. At once when nothing is left.
 *  The returned call stops waiting. */
export function whenPlayedOut(video: HTMLVideoElement, then: () => void): () => void {
  const events = ['timeupdate', 'waiting', 'seeking', 'ended'] as const
  const stop = () => {
    for (const event of events) video.removeEventListener(event, look)
  }
  const look = () => {
    if (left(video) > 0.5) return
    stop()
    then()
  }
  for (const event of events) video.addEventListener(event, look)
  look()
  return stop
}

/** Seconds that can still play from here without another byte. */
function left({ buffered, currentTime }: HTMLVideoElement): number {
  for (let i = 0; i < buffered.length; i++) {
    // The first picture of a film can sit a few frames after zero.
    if (buffered.start(i) <= currentTime + 0.3 && buffered.end(i) > currentTime) return buffered.end(i) - currentTime
  }
  return 0
}
