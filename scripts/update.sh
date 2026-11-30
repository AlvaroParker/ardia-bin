#!/usr/bin/env bash
# Points aur/PKGBUILD at an Ardia release and regenerates aur/.SRCINFO.
#
#   scripts/update.sh [--accept-recipe] VERSION
#
# The checksum comes from the release's update manifest, which upstream signs
# with the Ed25519 key in keys/ardia-linux-update.pem. A missing or invalid
# signature is an error.
#
# Ardia also ships its own PKGBUILD with each release. upstream/PKGBUILD is the
# last one a person compared with ours. If the release's differs, the update
# stops, because it may need a new dependency or install step. After reviewing
# the difference, --accept-recipe records the new one.
#
# Runs on Arch, as a normal user (makepkg refuses root).
set -euo pipefail

die() {
  echo "update.sh: $*" >&2
  exit 1
}

accept=0
if [[ "${1:-}" == --accept-recipe ]]; then
  accept=1
  shift
fi
[[ $# == 1 ]] || die "usage: scripts/update.sh [--accept-recipe] VERSION"
version=$1
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "not a stable version: $version"

root=$(cd "$(dirname "$0")/.." && pwd)
pkgbuild=$root/aur/PKGBUILD
current=$(sed -n 's/^pkgver=//p' "$pkgbuild")

if [[ "$version" == "$current" && "$accept" == 0 ]]; then
  echo "already at $current"
  exit 0
fi
newest=$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -n 1)
[[ "$newest" == "$version" ]] || die "$version is older than the packaged $current"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fetch() {
  curl -fsSL --retry 3 --proto '=https' -o "$work/$1" \
    "https://github.com/ardia-browser/ardia/releases/download/v$version/$1"
}

manifest=Ardia-$version-linux-update.txt
tarball=Ardia-$version-linux-x64.tar.xz
for file in "$manifest" "$manifest.sig"; do
  fetch "$file" || die "could not download $file; the release may not be signed"
done

openssl pkeyutl -verify -pubin -inkey "$root/keys/ardia-linux-update.pem" -rawin \
  -in "$work/$manifest" -sigfile "$work/$manifest.sig" >/dev/null ||
  die "$manifest has an invalid signature"

# The signature covers the version line, so an old manifest can't be replayed
# under a new version.
[[ "$(sed -n 1p "$work/$manifest")" == "ardia-linux-update 1" ]] || die "unknown manifest format"
[[ "$(sed -n 2p "$work/$manifest")" == "version $version" ]] || die "$manifest is for another version"
sha256=$(awk -v name="$tarball" '$1 == "tarball" && $2 == name { print $3 }' "$work/$manifest")
[[ "$sha256" =~ ^[0-9a-f]{64}$ ]] || die "$manifest has no checksum for $tarball"

# Upstream's PKGBUILD is not signed. It is only compared as text, never run.
recipe=ardia-bin-$version.src.tar.gz
fetch "$recipe" || die "could not download $recipe, Ardia's own PKGBUILD for this release"
bsdtar -xOf "$work/$recipe" ardia-bin/PKGBUILD >"$work/recipe.raw" || die "$recipe has no ardia-bin/PKGBUILD"
sed -e 's/^pkgver=.*/pkgver=VERSION/' -e "s/^sha256sums=.*/sha256sums=('SHA256')/" \
  "$work/recipe.raw" >"$work/recipe"
if [[ "$accept" == 0 ]] && ! diff -u --label upstream/PKGBUILD --label "$recipe" "$root/upstream/PKGBUILD" "$work/recipe"; then
  die "Ardia changed its own PKGBUILD (above). Apply what matters to aur/PKGBUILD, then run: scripts/update.sh --accept-recipe $version"
fi

sed -i \
  -e "s/^pkgver=.*/pkgver=$version/" \
  -e "s/^sha256sums=.*/sha256sums=('$sha256')/" \
  "$pkgbuild"
[[ "$version" == "$current" ]] || sed -i 's/^pkgrel=.*/pkgrel=1/' "$pkgbuild"
grep -qx "sha256sums=('$sha256')" "$pkgbuild" || die "could not set sha256sums in $pkgbuild"

cd "$root/aur"
makepkg --printsrcinfo >"$work/SRCINFO"
cat "$work/SRCINFO" >.SRCINFO
[[ "$accept" == 0 ]] || cat "$work/recipe" >"$root/upstream/PKGBUILD"
echo "updated $current to $version"
