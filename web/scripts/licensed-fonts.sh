#!/usr/bin/env bash
# Berkeley Mono's licensed files, kept out of this public repository in the clear. The repository holds them only as
# fonts-licensed/berkeley-mono.tar.enc (AES-256, key stretched with PBKDF2); the passphrase is the BERKELEY_MONO_KEY
# secret. CI unpacks them before it builds, and the build ships them when they are there (scripts/licensedFonts.ts).
#
#   BERKELEY_MONO_KEY=... scripts/licensed-fonts.sh pack     # fonts-licensed/berkeley-mono/*.woff2 -> the .enc file
#   BERKELEY_MONO_KEY=... scripts/licensed-fonts.sh unpack   # the .enc file -> fonts-licensed/berkeley-mono/
#
# Without the key or the file, unpack does nothing and the site falls back to the next face in --font-mono.
set -euo pipefail
cd "$(dirname "$0")/.."
blob=fonts-licensed/berkeley-mono.tar.enc
cipher=(-aes-256-cbc -pbkdf2 -iter 600000 -md sha256)

case "${1:-}" in
  pack)
    : "${BERKELEY_MONO_KEY:?Set BERKELEY_MONO_KEY to the passphrase}"
    ls fonts-licensed/berkeley-mono/*.woff2 >/dev/null
    tar -C fonts-licensed --exclude='*.txt' --exclude='.*' -cf - berkeley-mono |
      openssl enc -e "${cipher[@]}" -salt -pass env:BERKELEY_MONO_KEY -out "$blob"
    echo "Wrote $blob"
    ;;
  unpack)
    if [ -z "${BERKELEY_MONO_KEY:-}" ] || [ ! -f "$blob" ]; then
      echo "No Berkeley Mono key or file: building without it."
      exit 0
    fi
    openssl enc -d "${cipher[@]}" -pass env:BERKELEY_MONO_KEY -in "$blob" | tar -C fonts-licensed -xf -
    echo "Unpacked $(ls fonts-licensed/berkeley-mono/*.woff2 | wc -l | tr -d ' ') Berkeley Mono files."
    ;;
  *)
    echo "usage: $0 pack|unpack" >&2
    exit 2
    ;;
esac
