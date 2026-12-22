# Checking the remuxed soundtrack

Build Marquee-macOS in Debug, then run `scripts/audio-quality-check.sh` from the repository root. Pass the Debug products directory as the first argument if it differs from `build/dd/Build/Products/Debug`. The script needs FFmpeg with libx264, ALAC, MP2 and TrueHD encoders. It generates three seconds of distinct channel tones locally and uses the app's FlowKit build, decoder source and MPVKit frameworks.

To repeat the measurement inside the Mac app, use the generated file with the debug player check.

```sh
FLOW_CHECK_ONLY=audio-quality FLOW_CHECK_AUDIO_FIXTURE="$PWD/build/audio-check/reference.mkv" scripts/player-check.sh macos
```

The check reads the production remuxer's six half-second fragments through AVAssetReader and compares every PCM sample with the generated reference, allowing MP2 synthesis priming. It checks 5.1 ALAC, its stereo downmix, stereo MP2 and stereo TrueHD. It repeats the track sequence after a backward seek and after opening a fresh remuxer at the same position. The CLI also verifies that a clipped sample, a click at a join, a dropout and a channel swap each fail.

These are offline checks. Test the actual player controls, network reconnect, libmpv and physical speaker output separately.

## Known limitation

FFmpeg 6.0's experimental 5.1 TrueHD encoder produced a single multichannel substream. The bundled MPVKit decoder returned no samples for that fixture. Its decoder assigns a lone TrueHD substream a mono or stereo layout and rejected the six-channel matrix. See [FFmpeg's substream layout handling](https://github.com/FFmpeg/FFmpeg/blob/master/libavcodec/mlpdec.c#L419-L436). To reproduce, use the six-channel input for the third audio track by changing the last `-map 2` to `-map 1` in the fixture command and rerun the check. This result applies to that encoder output. Commercial multistream 5.1 and 7.1 TrueHD still require independent reference files.
