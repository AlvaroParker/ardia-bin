#!/usr/bin/env bash
# Pushes aur/ to the AUR. The first push creates the package there.
#
#   scripts/publish.sh [--dry-run]
#
# --dry-run commits to a temporary clone and shows the result without pushing.
#
# Environment:
#   AUR_SSH_PRIVATE_KEY          private key of the AUR account (default: your own SSH setup)
#   AUR_GIT_NAME, AUR_GIT_EMAIL  commit author, public and permanent on the AUR
#                                (default: github-actions[bot])
set -euo pipefail

die() {
  echo "publish.sh: $*" >&2
  exit 1
}

dry_run=0
case "${1:-}" in
  '') ;;
  --dry-run) dry_run=1 ;;
  *) die "usage: scripts/publish.sh [--dry-run]" ;;
esac

root=$(cd "$(dirname "$0")/.." && pwd)
files=(PKGBUILD .SRCINFO LICENSE)

full_version() {
  sed -nE 's/^\tpkg(ver|rel) = //p' "$1" | paste -sd-
}

name=$(sed -n 's/^pkgbase = //p' "$root/aur/.SRCINFO")
version=$(full_version "$root/aur/.SRCINFO")
[[ -n "$name" && -n "$version" ]] || die "aur/.SRCINFO has no pkgbase or version"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod 700 "$work"
cp "$root/keys/aur_known_hosts" "$work/known_hosts"
ssh="ssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$work/known_hosts -o BatchMode=yes"
if [[ -n "${AUR_SSH_PRIVATE_KEY:-}" ]]; then
  (umask 077 && printf '%s\n' "$AUR_SSH_PRIVATE_KEY" >"$work/key")
  ssh+=" -o IdentitiesOnly=yes -i $work/key"
fi
unset AUR_SSH_PRIVATE_KEY
export GIT_SSH_COMMAND=$ssh

git -c init.defaultBranch=master clone "ssh://aur@aur.archlinux.org/$name.git" "$work/repo"
cd "$work/repo"

published=
[[ ! -f .SRCINFO ]] || published=$(full_version .SRCINFO)
if [[ -n "$published" ]]; then
  newest=$(printf '%s\n%s\n' "$published" "$version" | sort -V | tail -n 1)
  [[ "$newest" == "$version" ]] || die "the AUR already has $published, newer than $version"
fi

git rm -rq --cached --ignore-unmatch .
for file in "${files[@]}"; do
  cp "$root/aur/$file" "$file"
done
git add -- "${files[@]}"

if git rev-parse -q --verify HEAD >/dev/null && git diff --cached --quiet; then
  echo "$name $version is already on the AUR"
  exit 0
fi

if [[ -z "$published" ]]; then
  message="Initial release: $version"
elif [[ "$published" != "$version" ]]; then
  message="Update to $version"
else
  message=$(git -C "$root" log -1 --format=%s -- aur)
fi
git \
  -c user.name="${AUR_GIT_NAME:-github-actions[bot]}" \
  -c user.email="${AUR_GIT_EMAIL:-41898282+github-actions[bot]@users.noreply.github.com}" \
  commit -q -m "$message"
git --no-pager show --stat --format='%an <%ae>: %s' HEAD

if [[ "$dry_run" == 1 ]]; then
  echo "dry run: pushed nothing"
  exit 0
fi
git push origin HEAD:master
echo "published $name $version"
