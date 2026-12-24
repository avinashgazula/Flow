# Apple playback probe

The probe repackages the first video track supported by the web remuxer from Matroska into a short fragmented MP4. It copies compressed video and keeps the format metadata produced by the shared core. The resulting file can be opened with AVPlayer to check for a visible picture. The probe omits audio and subtitles. Production playback uses the existing Swift implementation.

With Xcode and stable Rust on a Mac, build the Swift command-line probe and the static library for arm64 iOS and tvOS devices and simulators.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-tvos aarch64-apple-tvos-sim
output=$(mktemp -d)
web/crates/flow-remux/native/build.sh "$output"
"$output/remux-preview" web/crates/flow-remux/fixtures/many-tracks.mkv "$output/preview.mp4"
```

For a large MKV, pass its first bytes as the input file and supply the original file size in bytes as the third argument. The tool writes up to about ten seconds of video from complete fragments. Its timing measures remuxing after the input is locally available.

To check that AVPlayer presents picture, point the Marquee tvOS debug playback check at the output and set `FLOW_CHECK_ONLY=formats` and `FLOW_CHECK_REQUIRE_PICTURE=1` in the app environment. Simulator playback verifies compatibility with AVPlayer. Dolby Vision output and frame cadence on a television require a hardware run.
