#!/bin/bash
# After building Marquee-macOS in Debug, run scripts/audio-quality-check.sh [Debug products directory].
# The generated fixture can also be used with FLOW_CHECK_ONLY=audio-quality FLOW_CHECK_AUDIO_FIXTURE=<absolute path>.
set -euo pipefail
cd "$(dirname "$0")/.."
d=${1:-build/dd/Build/Products/Debug}
out=build/audio-check
mkdir -p "$out"
# Six half-second segments. Distinct, odd frequencies make a repeated or skipped segment audible in the residual.
ffmpeg -v error -y -f lavfi -i color=black:s=32x32:r=10:d=3 \
    -f lavfi -i 'aevalsrc=0.1*sin(2*PI*441*t)|0.1*sin(2*PI*621*t)|0.1*sin(2*PI*821*t)|0.1*sin(2*PI*80*t)|0.1*sin(2*PI*1001*t)|0.1*sin(2*PI*1161*t):c=5.1:s=48000:d=3' \
    -f lavfi -i 'aevalsrc=0.1*sin(2*PI*541*t)|0.1*sin(2*PI*761*t):s=48000:d=3' \
    -map 0 -map 1 -map 2 -map 2 -c:v libx264 -g 5 -bf 0 -c:a:0 alac -sample_fmt:a:0 s16p -c:a:1 mp2 -b:a:1 320k \
    -c:a:2 truehd -sample_fmt:a:2 s32 -strict -2 "$out/reference.mkv"

src=Packages/FlowDecoders/Sources
swiftc -O -D DEBUG -I "$d" -Xlinker "-F$d" -I "$src/CFFmpegDecoders/include" "$d/FlowKit.o" \
    "$src/FlowDecoders/FFmpegAudioDecoders.swift" "$src/FlowDecoders/AudioQualityCheck.swift" scripts/audio-quality-check.swift \
    -framework Libavcodec -framework Libavutil -framework Libdav1d -framework Libuavs3d -framework VideoToolbox \
    -framework AudioToolbox -framework CoreMedia -framework CoreVideo -framework lcms2 -framework Libswresample \
    -lz -lbz2 -liconv -lc++ -o "$out/check"
"$out/check" "$out/reference.mkv"
