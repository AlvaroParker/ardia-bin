#!/usr/bin/env bash
# Points aur/PKGBUILD at an Ardia release and regenerates aur/.SRCINFO.
#
#   scripts/update.sh 0.2.50
#
# The checksum comes from the release's update manifest, which upstream signs
# with the Ed25519 key in keys/ardia-linux-update.pem. A missing or invalid
# signature is an error. Runs on Arch, as a normal user (makepkg refuses root).
set -euo pipefail

die() {
  echo "update.sh: $*" >&2
  exit 1
}

[[ $# == 1 ]] || die "usage: scripts/update.sh VERSION"
version=$1
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "not a stable version: $version"

root=$(cd "$(dirname "$0")/.." && pwd)
pkgbuild=$root/aur/PKGBUILD
current=$(sed -n 's/^pkgver=//p' "$pkgbuild")

if [[ "$version" == "$current" ]]; then
  echo "already at $current"
  exit 0
fi
newest=$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -n 1)
[[ "$newest" == "$version" ]] || die "$version is older than the packaged $current"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

manifest=Ardia-$version-linux-update.txt
tarball=Ardia-$version-linux-x64.tar.xz
for file in "$manifest" "$manifest.sig"; do
  curl -fsSL --retry 3 --proto '=https' -o "$work/$file" \
    "https://github.com/ardia-browser/ardia/releases/download/v$version/$file" ||
    die "could not download $file; the release may not be signed"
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

sed -i \
  -e "s/^pkgver=.*/pkgver=$version/" \
  -e 's/^pkgrel=.*/pkgrel=1/' \
  -e "s/^sha256sums=.*/sha256sums=('$sha256')/" \
  "$pkgbuild"
grep -qx "sha256sums=('$sha256')" "$pkgbuild" || die "could not set sha256sums in $pkgbuild"

cd "$root/aur"
makepkg --printsrcinfo >"$work/SRCINFO"
cat "$work/SRCINFO" >.SRCINFO
echo "updated $current to $version"
