# Shared fixtures

Cases the apps (FlowKit's Swift tests) and the website (vitest) both check, so a rule can't say one thing on a TV and
another in a browser. Each file is a list of inputs with the answer both must give. When a real server, playlist or
panel sends something new, add it here, not to one side's tests.

| File | Checked by |
| --- | --- |
| `durations.json` | `SharedFixtureTests` and `web/src/lib/shared.fixtures.test.ts` |
| `channel-groups.json` | same |
| `m3u.json` | same |
| `xtream-live-streams.json` | same |
| `new-episode.json` | same |
