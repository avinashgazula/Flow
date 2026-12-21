# Playback audit, December 20, 2026

Baseline: beta 46, build 61, commit `923d2326`. The changes reviewed here follow that release.

## Why the same symptoms escaped

| Failure | Why the old checks missed it | Change |
|---|---|---|
| Broken replacement took multiple retries | The title had played before, so both engine failure handlers treated the new file like a mid-film outage. Four built-in waits could add up to 37 seconds. The original fallback check started with a broken file. | Use the current source’s start state when deciding whether to retry. Reset retry history between files. Test switching from a working clip to a missing one on both engines. |
| Wrong place after a rejected replacement | An error clip could replace the measured duration before the player rejected it. A second switch could copy that duration or the failed file’s clock. | Reject short clips before accepting their length. Retain the last working position through a failed switch. |
| Rapidly reopened iPhone player retained state | SwiftUI could reuse the outgoing controls. A new session did not always get the layer callback. One short clip reached the end while the new readiness check was waiting. | Give controls a per-session identity and replace the PiP controller when its player layer changes. The check timed out waiting for the new layer. A black screen on a physical device remains unconfirmed. |
| Successful iPhone test despite untested seeking | The format runner accepted seek targets and a picture flag on iPhone but only exercised them on Apple TV. Video cases did not check audio availability. | Check native layer readiness or built-in video configuration, require an audio track when requested and exercise forward and backward seeks on iOS. |
| Green push despite gaps in the full suite | The push workflow ran a subset. The documentation described the full suite as running on every push. | Run a focused bundled-media check with the iOS UI build. A check with zero assertions now fails. Keep network and physical-device checks separate. |

## Evidence

- On an iPhone 17 Pro simulator, nine real streams from three feature films passed 63 checks. Six used the built-in decoder and three used AVPlayer. Startup took 5.7–12.3 seconds. Each test checked runtime, startup, audio availability and progress, then jumped to 120 seconds and back to 35. The tests used an isolated player with no account sign-in, library changes or progress reporting to the media server.
- A second run on the updated app covered four of those streams and passed 28 checks. Both engines were represented. The bundled iOS check with picture readiness enabled passed 23 checks.
- FlowKit ran 1,153 tests with five skipped and no failures. The web suite passed 3,141 unit tests and 60 Chromium media tests across desktop and phone configurations, including backward seeking into discarded frames.
- The prior full run’s player failures concerned a test expecting position transfer between a ten-minute and a thirty-minute presentation. Beta 46 already separates those cases. The iPad Library and Apple TV toolbar focus tests each passed three times locally. The earlier CI failures remain unexplained.
- iOS, tvOS and macOS builds passed. The complete iPhone player check recorded 213 passes and one failure. During concurrent simulator work, the built-in player advanced 0.7 seconds in a two-second window against a minimum of 1.2. The same scenario passed 17 of 17 checks in isolation, advancing 2.1 seconds. The threshold is unchanged. This does not rule out a startup stall under load.

## Follow-up checks

The macOS CI runner missed the narrow timing window in a source search test. The test now checks
deadlines directly. Source searches use a monotonic clock and sleep until the deadline. Pressing
Play during a background search gives it one fresh timeout. Subsequent presses cannot keep extending it.

The first focused simulator run passed 45 checks. The built-in engine opened AudioUnit and advanced
two seconds in two seconds. AVPlayer retained each of three audio selections after seeking. The earlier
real-stream runs checked track availability only. They predate the new audio output assertion.

After all three platform builds finished, the full iPhone simulator run logged 219 passes with no
failures or retries. The built-in player advanced 2.0 seconds in the same two-second window that
previously fell short under load. Editing the running shell script interrupted its final reporting
step. Reprocessing the completed app log confirmed all 219 checks. The updated script then passed the 27 focused checks end to end.

## Independent review of 7dccd540

- A failed or interrupted switch could discard the viewer’s position between opening a file and playing
  it. The session now retains the last working position and duration across attempts. Manual seeks
  update the target during a switch. Incompatible cuts start over on their first playing tick, so a
  failed cut cannot erase the position for the next file. If a seek is ignored, two seconds of advancing
  media let the session follow the actual clock. A bundled simulator check exercises a second
  switch and a failure after opening, including an early seek completion and a stale zero tick.
- A Jellyfin search that already had files could wait on intro or credits markers after cancellation.
  The grace period now covers files from either the item document or PlaybackInfo. Cancellation
  reaches the marker task too. Both routes responded to a half-second timeout in 1.03 seconds combined.
  The 60-second retry window controls when a retry may start. An attempt already running has its own limit.
- Two boundaries in one Matroska cluster sent the same audio to both segments. The planner now
  waits for a cue in a later cluster, which can make a segment longer. With a simulated second cue,
  the original code delivered 2,899 packets from the 2,400-packet TrueHD fixture. The corrected code
  delivered 2,400. A separate local check repacked the first two clusters of the fixture into one,
  preserving the keyframes at 0 and 0.5 seconds. The three resulting segments fed the decoder the same
  TrueHD bytes in order as the original file. This checks packet delivery before decoding.
- FlowKit ran 1,157 tests with five skips and no failures. A controlled timer test now covers the
  second sleep when a background search is promoted during its first wait.

## Remaining risks

A decoder reporting output and a moving clock cannot demonstrate clean speaker sound or continuous motion. Physical speaker output, AirPlay, Picture in Picture transitions, remote ring gestures and long sessions with changing network conditions still need device coverage. These results cover selected streams, not the entire provider catalogue. No private stream link belongs in a fixture or a CI artifact. See [Testing Marquee](TESTING.md) for the repeatable checks.
