# Theora playback on tvOS

The tvOS app links the FFmpeg Theora decoder and a codec registration table built against the LGPL MPVKit `1.1.0-n9.0.2` libraries. The table preserves the bundled codecs and their registration order. `project.yml` selects the device or simulator objects.

Rebuild these objects when changing the MPVKit or FFmpeg pin. Point the script at the resolved LGPL MPVKit framework in Xcode's `SourcePackages/artifacts/mpvkit/Libavcodec` directory.

```sh
python3 scripts/build-tvos-theora.py /path/to/Libavcodec.xcframework
```

The decoder and registration code come from [FFmpeg n9.0.2](https://github.com/FFmpeg/FFmpeg/tree/n9.0.2). The script verifies the source archive and reconstructs the table from MPVKit's original object. The [LGPL 2.1 license](../Sources/FlowDecoders/Resources/COPYING.LGPLv2.1) is bundled with the app.
