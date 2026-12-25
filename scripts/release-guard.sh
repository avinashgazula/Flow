#!/bin/bash
# What has to hold for a release to be the commit it says it is (used by local-release.sh).
#
# Usage: scripts/release-guard.sh clean                          nothing in the checkout differs from its commit
#        scripts/release-guard.sh tag <tag> <commit>             the tag is free, or already names exactly that commit
#        scripts/release-guard.sh assets <tag> <repo> [--replace]   a published release's files aren't replaced by accident
set -euo pipefail

fail() { echo "$1" >&2; exit 1; }

case "${1:-}" in
  clean)
    changed=$(git status --porcelain --untracked-files=no)
    [ -z "$changed" ] || fail "These files differ from the commit being released. Commit them or put them back first:
$changed"
    # XcodeGen and the packages take in whatever lies in these folders, committed or not.
    extra=$(git ls-files --others --exclude-standard -- Flow Packages Shared Widgets TopShelf Config testdata project.yml)
    [ -z "$extra" ] || fail "These files would be built in but aren't in the commit. Commit or move them first:
$extra"
    ;;
  tag)
    tag="${2:?Missing tag}"; commit="${3:?Missing commit}"
    here=$(git rev-parse -q --verify "refs/tags/$tag^{commit}" || true)
    [ -z "$here" ] || [ "$here" = "$commit" ] || fail "$tag is $here in this checkout, and this build is $commit. Use a new version."
    # An annotated tag names its commit on a second line, ending in ^{}.
    listed=$(git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}") || fail "Couldn't ask GitHub which commit $tag is. Try again."
    there=$(awk 'END { print $1 }' <<< "$listed")
    [ -z "$there" ] || [ "$there" = "$commit" ] || fail "$tag is $there on GitHub, and this build is $commit. Use a new version."
    ;;
  assets)
    tag="${2:?Missing tag}"; repo="${3:?Missing repo}"
    [ "${4:-}" = "--replace" ] && exit 0
    assets=$(gh release view "$tag" --repo "$repo" --json assets -q '.assets[].name' 2>/dev/null) || exit 0
    [ -z "$assets" ] || fail "$tag is already published with its files. Use a new version, or --replace to put this build in its place."
    ;;
  *) fail "Usage: scripts/release-guard.sh clean | tag <tag> <commit> | assets <tag> <repo> [--replace]" ;;
esac
