#!/usr/bin/env bash
# Prints the newest stable Ardia version that ships a Linux tarball.
#
# The "latest" release is not a safe answer: upstream also publishes engine,
# Android, Windows and nightly releases, and a stable release can go out without
# Linux files when its Linux build fails.
#
# Needs an authenticated gh (GH_TOKEN in CI).
set -euo pipefail

# shellcheck disable=SC2016 # $version is a jq variable
version=$(
  gh api 'repos/ardia-browser/ardia/releases?per_page=100' --paginate --jq '
    .[]
    | select((.draft or .prerelease) | not)
    | select(.tag_name | test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))
    | .tag_name[1:] as $version
    | select(any(.assets[]; .name == "Ardia-\($version)-linux-x64.tar.xz"))
    | $version' |
    sort -V | tail -n 1
)

if [[ -z "$version" ]]; then
  echo "latest-release.sh: no stable Ardia release has a Linux tarball" >&2
  exit 1
fi
echo "$version"
