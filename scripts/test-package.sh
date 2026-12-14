#!/usr/bin/env bash
# Builds aur/ in a clean Arch Linux container, installs the result and checks it.
# From the repository root:
#
#   docker run --rm -v "$PWD:/repo:ro" archlinux:base-devel /repo/scripts/test-package.sh
#
# It installs packages and creates a user, so it only runs inside a container.
set -euo pipefail

die() {
  echo "test-package.sh: $*" >&2
  exit 1
}

[[ -e /.dockerenv || -e /run/.containerenv ]] || die "run this inside a throwaway container"
[[ $EUID == 0 ]] || die "run this as root"

root=$(cd "$(dirname "$0")/.." && pwd)
build=/home/builder/aur

pacman -Syu --noconfirm --needed namcap
useradd --create-home builder
echo 'builder ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/builder
mkdir "$build"
cp "$root"/aur/{PKGBUILD,.SRCINFO,LICENSE} "$build"
chown -R builder: "$build"
cd "$build"

runuser -u builder -- makepkg --printsrcinfo | diff -u .SRCINFO - ||
  die ".SRCINFO is out of date; run: makepkg --printsrcinfo > .SRCINFO"

runuser -u builder -- makepkg --syncdeps --noconfirm
packages=(*.pkg.tar.*)
[[ ${#packages[@]} == 1 ]] || die "expected one package, got: ${packages[*]}"

# namcap exits 0 whatever it finds, so look for error lines.
namcap PKGBUILD "${packages[0]}" | tee /tmp/namcap.log
if grep -qE ' E: ' /tmp/namcap.log; then
  die "namcap reported errors"
fi

pacman -U --noconfirm "${packages[0]}"
name=$(sed -n 's/^pkgname=//p' PKGBUILD)

# Only the declared dependencies are installed here, so a library that can't be
# found is a dependency the PKGBUILD lacks. The Qt shims are optional.
missing=0
while read -r file; do
  [[ -f "$file" && ! -L "$file" && "$file" != */libqt[56]_shim.so ]] || continue
  [[ "$(head -c 4 "$file" | tr -d '\0')" == $'\x7fELF' ]] || continue
  if ldd "$file" 2>/dev/null | grep 'not found'; then
    echo "^ needed by $file" >&2
    missing=1
  fi
done < <(pacman -Qlq "$name")
[[ "$missing" == 0 ]] || die "the PKGBUILD lacks dependencies"

if pacman -Qlq "$name" | grep -v '^/usr/'; then
  die "the package installs files outside /usr"
fi

[[ "$(stat -c '%a %U' /usr/lib/ardia/chrome-sandbox)" == "4755 root" ]] ||
  die "chrome-sandbox is not setuid root"
setuid=$(pacman -Qlq "$name" | while read -r file; do [[ ! -f "$file" || ! -u "$file" ]] || echo "$file"; done)
[[ "$setuid" == /usr/lib/ardia/chrome-sandbox ]] || die "unexpected setuid files: $setuid"

policy=/usr/share/polkit-1/actions/dev.ardia.linux.policy
grep -q 'id="dev.ardia.linux.reauthenticate"' "$policy" || die "the polkit policy lost its reauthenticate action"
if grep -q 'policykit.exec.path' "$policy"; then
  die "the polkit policy still lets a helper run as root"
fi

[[ "$(< /usr/lib/ardia/package-manager)" == pacman ]] ||
  die "Ardia's package-manager file must identify pacman"
[[ "$(runuser -u builder -- /usr/lib/ardia/ardia-update kind)" == managed ]] ||
  die "Ardia doesn't see that pacman manages it, so it may try to update itself"
runuser -u builder -- ardia --version

echo "ok: ${packages[0]}"
