#!/bin/bash
# Fast local Apple Silicon release builder and publisher for Marquee.
# Builds iOS, tvOS, and macOS Release binaries locally in a few minutes, packages IPAs and zip,
# creates/updates the GitHub Release (so release.yml's check job skips redundant macOS CI queues),
# and updates the `altstore` branch source.json.
#
# Usage: scripts/local-release.sh <tag> [--build-number N] [--dry-run] [--replace]
#        --replace puts this build in place of the files a published release already has.
# It builds only a committed checkout, under a tag that is free or already that commit (scripts/release-guard.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

tag="${1:?Usage: scripts/local-release.sh <tag> [--build-number N] [--dry-run] [--replace]}"
shift

build_number=""
dry_run=0
replace=""
while [ $# -gt 0 ]; do
  case "$1" in
    --build-number)
      build_number="${2:?Missing build number}"
      shift 2
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    --replace)
      replace=--replace
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if ! [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || ! git check-ref-format "refs/tags/$tag"; then
  echo "Invalid version tag: '$tag'" >&2
  exit 1
fi

command -v xcodegen >/dev/null || { echo "xcodegen is required." >&2; exit 1; }
command -v gh >/dev/null || { echo "gh CLI is required." >&2; exit 1; }
if [ "$dry_run" -eq 0 ]; then
  gh auth status >/dev/null || { echo "gh CLI is not authenticated." >&2; exit 1; }
fi

if [ -z "$build_number" ]; then
  git fetch origin altstore --quiet 2>/dev/null || true
  altstore_max=$(git show origin/altstore:source.json 2>/dev/null | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
    nums = [int(v.get("buildVersion", 0)) for a in data.get("apps", []) for v in a.get("versions", []) if str(v.get("buildVersion", "")).isdigit()]
    print(max(nums) if nums else 0)
except Exception:
    print(0)
' || echo 0)
  commit_count=$(git rev-list --count HEAD)
  if [ "${altstore_max:-0}" -ge 1 ]; then
    build_number=$((altstore_max + 1))
  else
    build_number="$commit_count"
  fi
fi

version="${tag#v}"
marketing_version="${version%%-*}"
# What the About page calls it, as the update notice does.
release_name=""
case "$version" in *-beta.*) release_name="Beta ${version##*-beta.}" ;; esac
appstore=NO
case "$tag" in *-appstore*) appstore=YES ;; esac

repo=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || echo "avinashgazula/Flow")
built_commit=$(git rev-parse HEAD)
# Whether this may be released, before the builds and again before anything is published.
may_publish() {
  [ "$(git rev-parse HEAD)" = "$built_commit" ] || { echo "The checkout moved to another commit during the build. Start again." >&2; exit 1; }
  scripts/release-guard.sh tag "$tag" "$built_commit"
  scripts/release-guard.sh assets "$tag" "$repo" $replace
}
scripts/release-guard.sh clean
[ "$dry_run" -eq 1 ] || may_publish
work_dir="build/local-release"
dist_dir="dist"
# The three builds need about 6 GB, and one that runs out of room fails half-way.
scripts/free-space.sh --if-below 12
rm -rf "$dist_dir" "$work_dir/altstore-info"
mkdir -p "$dist_dir" "$work_dir/altstore-info" build/spm-cache

echo "Preparing release $tag (version $marketing_version, build $build_number, repo $repo) at $built_commit..."

store=()
if [ "$appstore" = YES ]; then
  scripts/prepare-store-build.sh
  store=(-xcconfig Config/AppStore.xcconfig)
fi

xcodegen generate --quiet
# The store build changes the checkout on purpose; any other is the commit and nothing else, the generated project included.
[ "$appstore" = YES ] || scripts/release-guard.sh clean

for leg in \
  "iOS|Marquee-iOS|generic/platform=iOS|Release-iphoneos|Marquee-iOS.ipa" \
  "tvOS|Marquee-tvOS|generic/platform=tvOS|Release-appletvos|Marquee-tvOS.ipa" \
  "macOS|Marquee-macOS|generic/platform=macOS|Release|Marquee-macOS.zip"; do
  IFS='|' read -r name scheme destination products asset <<< "$leg"
  echo "==> Building $name ($scheme)..."
  xcodebuild build ${store[@]+"${store[@]}"} \
    -project Marquee.xcodeproj \
    -scheme "$scheme" \
    -destination "$destination" \
    -configuration Release \
    -derivedDataPath "$work_dir/dd" \
    -clonedSourcePackagesDirPath build/spm-cache \
    FLOW_BUNDLE_ID=com.example.flow \
    FLOW_TMDB_API_KEY= \
    FLOW_TVDB_API_KEY= \
    FLOW_TRAKT_CLIENT_ID= \
    FLOW_TRAKT_CLIENT_SECRET= \
    FLOW_SIMKL_CLIENT_ID= \
    FLOW_ACCOUNT_SERVER_HOST= \
    MARKETING_VERSION="$marketing_version" \
    CURRENT_PROJECT_VERSION="$build_number" \
    FLOW_RELEASE_NAME="$release_name" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    > "$work_dir/build-$name.log" 2>&1 || {
      echo "Build failed for $name. Last errors:" >&2
      grep -E "error:" "$work_dir/build-$name.log" | sort -u | head -40 >&2
      exit 1
    }

  app="$work_dir/dd/Build/Products/$products/Marquee.app"
  test -d "$app" || { echo "Missing built app at $app" >&2; exit 1; }
  if [ "$appstore" = YES ]; then
    scripts/verify-store-bundle.sh "$app"
  fi

  # Crash and hang reports hold addresses. These turn them back into names (scripts/diagnostics.sh), and only this build's do.
  symbols="${MARQUEE_SYMBOLS:-$HOME/Library/Application Support/Marquee Symbols}/$build_number"
  mkdir -p "$symbols"
  for dsym in "$work_dir/dd/Build/Products/$products"/Marquee*.dSYM; do
    [ -d "$dsym" ] && rm -rf "$symbols/$name.dSYM" && cp -R "$dsym" "$symbols/$name.dSYM"
  done

  echo "==> Packaging $asset..."
  if [ "$name" = macOS ]; then
    codesign --force --deep --sign - "$app"
    ditto -c -k --keepParent "$app" "$dist_dir/$asset"
  else
    rm -rf "$work_dir/Payload"
    mkdir -p "$work_dir/Payload"
    cp -R "$app" "$work_dir/Payload/"
    (cd "$work_dir" && zip -qry "../../$dist_dir/$asset" Payload)
    rm -rf "$work_dir/Payload"
  fi

  if [ "$name" = iOS ] && [ "$appstore" != YES ]; then
    codesign -d --entitlements :- "$app" > "$work_dir/entitlements.plist" 2>/dev/null || true
    python3 scripts/altstore-source.py info \
      --plist "$app/Info.plist" \
      --ipa "$dist_dir/$asset" \
      --entitlements "$work_dir/entitlements.plist" \
      --out "$work_dir/altstore-info/info.json"
    cat "$work_dir/altstore-info/info.json"
  fi
done

ls -lh "$dist_dir"

if [ "$dry_run" -eq 1 ]; then
  echo "Dry run complete; artifacts remain in $dist_dir."
  exit 0
fi

may_publish
[ "$appstore" = YES ] || scripts/release-guard.sh clean

notes_file="$work_dir/notes.md"
if [ "$appstore" = YES ]; then
  title="Marquee ${version} (App Store build)"
  cat > "$notes_file" <<'EOF'
### The App Store build

This is the build meant for the App Store, for trying before it is submitted. It plays only what you serve yourself: Jellyfin, Emby and Plex servers, WebDAV shares and IPTV. Stream add-ons, torrents and debrid services are left out, and so are release-scene labels. Like the Store app, it connects to servers on your local network over plain HTTP, and to anything else only over HTTPS.

These builds are **unsigned**. Install `Marquee-iOS.ipa` with AltStore, SideStore or Sideloadly, `Marquee-tvOS.ipa` with Sideloadly, and open the Mac app with right-click → Open the first time. It isn't in the AltStore source: the betas there keep every feature.
EOF
else
  title="Marquee ${version}"
  cat > "$notes_file" <<EOF
### Installing

These builds are **unsigned**.

- **iPhone and iPad:** install \`Marquee-iOS.ipa\` with AltStore, SideStore, FlareStore or Sideloadly, which sign it with your own Apple ID. In AltStore or SideStore, add the source \`https://raw.githubusercontent.com/${repo}/altstore/source.json\` once and every new release appears there as an update.
- **Apple TV:** install \`Marquee-tvOS.ipa\` with Sideloadly, or sign it yourself and install it with Xcode.
- **Mac:** unzip \`Marquee-macOS.zip\`, move Marquee to Applications, then right-click it and choose Open the first time.

Connect your media server on first launch. You can add a TMDB key in Settings.
EOF
fi

prerelease=()
case "$tag" in *-*) prerelease=(--prerelease) ;; esac

if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
  echo "==> Updating assets on existing release $tag..."
  gh release upload "$tag" "$dist_dir"/* --clobber --repo "$repo"
else
  echo "==> Publishing release $tag..."
  gh release create "$tag" "$dist_dir"/* --draft --target "$built_commit" --title "$title" --notes-file "$notes_file" --generate-notes ${prerelease[@]+"${prerelease[@]}"} --repo "$repo"
  gh release edit "$tag" --draft=false --repo "$repo"
fi
git fetch origin --tags --quiet
# GitHub made the tag: it has to be the commit that was built, before anyone is offered the update.
scripts/release-guard.sh tag "$tag" "$built_commit"

if [ "$appstore" != YES ] && [ -f "$work_dir/altstore-info/info.json" ]; then
  echo "==> Updating AltStore source..."
  date_iso=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  origin_url=$(git remote get-url origin)
  alt_dir="$work_dir/altstore-branch"
  rm -rf "$alt_dir"
  if git ls-remote --exit-code --heads "$origin_url" altstore >/dev/null 2>&1; then
    git clone -q --depth 1 --branch altstore "$origin_url" "$alt_dir"
  else
    git init -q -b altstore "$alt_dir"
  fi
  cp Flow/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png "$alt_dir/icon.png"
  python3 scripts/altstore-source.py update \
    --source "$alt_dir/source.json" \
    --info "$work_dir/altstore-info/info.json" \
    --tag "$tag" \
    --repo "$repo" \
    --date "$date_iso"
  (
    cd "$alt_dir"
    git add -A
    if ! git diff --cached --quiet; then
      git commit -q -m "Add Marquee ${version} to the AltStore source"
      # The icon alone is over a megabyte, and GitHub turns down a larger push sent in pieces.
      git -c http.postBuffer=157286400 push -q "$origin_url" HEAD:altstore
    fi
  )
fi

scripts/free-space.sh
echo "==> Done! Published $tag."
