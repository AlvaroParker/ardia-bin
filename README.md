# unofficial-ardia-bin

Arch Linux package for [Ardia](https://ardia.dev), built from the official prebuilt Linux release. Nothing is
compiled. This project is not affiliated with Ardia.

The package is called `unofficial-ardia-bin` because Ardia plans to publish `ardia-bin` itself. The two conflict, so
pacman replaces one with the other.

## Install

```bash
paru -S unofficial-ardia-bin   # or yay, or any other AUR helper
```

Or from this repository:

```bash
cd aur && makepkg -si
```

Ardia's own update notice doesn't know about this package. It may tell you to build `ardia-bin` from the release page.
Update through pacman or your AUR helper instead.

## Layout

| Path | Purpose |
| --- | --- |
| `aur/` | The exact contents of the AUR repository |
| `scripts/latest-release.sh` | Finds the newest stable release with a Linux tarball |
| `scripts/update.sh` | Points the PKGBUILD at a release, after checking its signature |
| `scripts/test-package.sh` | Builds, installs and checks the package in an Arch container |
| `scripts/publish.sh` | Pushes `aur/` to the AUR |
| `keys/` | Ardia's release signing key and the AUR's SSH host keys |
| `upstream/PKGBUILD` | Ardia's own PKGBUILD, as last compared with ours |
| `.github/workflows/aur.yml` | Runs the scripts above |

## How updates work

The [workflow](.github/workflows/aur.yml) looks for a new Ardia release every three hours. GitHub can't notify one
repository about another's releases, so it has to poll. When there is a new version:

1. **prepare** downloads the release's update manifest, verifies its Ed25519 signature, and takes the checksum from it.
   It also compares the PKGBUILD that Ardia ships in the release with `upstream/PKGBUILD`, and stops if they differ.
2. **test** builds and installs the package in a clean container. It fails on missing dependencies, unexpected setuid
   files, or a polkit policy that lets Ardia run something as root.
3. **publish** checks that the files are still the ones prepare wrote, pushes them to the AUR, then commits the new
   version to `main`.

Only the publish job can read the AUR key, and it runs no upstream code. If a step fails, `main` keeps the old version
and the next run tries again.

Nightlies are ignored.

## One-time setup

1. Create an account at <https://aur.archlinux.org/register>.

2. Create a key used only for this, and paste `aur_ed25519.pub` into My Account › SSH Public Key:

   ```bash
   ssh-keygen -t ed25519 -N '' -C unofficial-ardia-bin -f aur_ed25519
   cat aur_ed25519.pub
   ```

3. Push this repository, then create the `aur` environment so that only `main` can read the key:

   ```bash
   git push -u origin main
   gh api -X PUT repos/{owner}/{repo}/environments/aur \
     -F 'deployment_branch_policy[protected_branches]=false' \
     -F 'deployment_branch_policy[custom_branch_policies]=true'
   gh api -X POST repos/{owner}/{repo}/environments/aur/deployment-branch-policies -f name=main
   gh secret set AUR_SSH_PRIVATE_KEY --env aur < aur_ed25519
   ```

4. Optional: set the commit author shown on the AUR. It is public and can't be changed later. The default is
   `github-actions[bot]`.

   ```bash
   gh variable set AUR_GIT_NAME --env aur --body 'Your Name'
   gh variable set AUR_GIT_EMAIL --env aur --body 'you@example.com'
   ```

5. Publish for the first time. This creates the package on the AUR:

   ```bash
   gh workflow run AUR
   ```

6. Delete the local key files: `rm aur_ed25519 aur_ed25519.pub`.

To approve each update by hand, add yourself as a required reviewer on the `aur` environment.

## Maintenance

**Packaging fix.** Edit `aur/PKGBUILD`, raise `pkgrel`, regenerate `.SRCINFO` and push to `main`. The workflow tests and
publishes it. Don't edit the AUR repository directly, because the next update overwrites it.

```bash
(cd aur && makepkg --printsrcinfo > .SRCINFO)
docker run --rm -v "$PWD:/repo:ro" archlinux:base-devel /repo/scripts/test-package.sh
```

**Ardia changed its own PKGBUILD.** The workflow stops and its log shows the difference. A new dependency or install
step there usually belongs in `aur/PKGBUILD` too. Record the new recipe, make your changes, test, and push to `main`:

```bash
scripts/update.sh --accept-recipe 0.2.50   # the version that failed
# edit aur/PKGBUILD if needed, then regenerate .SRCINFO and test as above
```

**A release has no signed manifest.** Ardia ships a release unsigned when its signing step fails, and the workflow then
stops. Check the tarball yourself, set `pkgver` and `pkgrel`, run `updpkgsums` in `aur/`, and continue as above.

**The signature check fails.** Treat it as a security problem until you know better. If Ardia rotated its key, confirm
that with the project before replacing `keys/ardia-linux-update.pem`.

**The test reports a missing library.** Add the package that owns it to `depends`.

**Ardia publishes `ardia-bin`.** The AUR doesn't allow duplicate packages. Request a merge of this package into
`ardia-bin` from the package page on the AUR.

**Updates stopped.** GitHub disables scheduled workflows after 60 days without commits. Re-enable it in the Actions tab.

Watch the comments and out-of-date flags on the AUR page. The AUR
[requires](https://wiki.archlinux.org/title/AUR_submission_guidelines#Maintaining_packages) a maintainer to look after
automated packages.

## License

The scripts and the package recipe are under the [0BSD license](LICENSE). `upstream/PKGBUILD` and
`keys/ardia-linux-update.pem` come from [Ardia](https://github.com/ardia-browser/ardia), whose own source files are
under Apache-2.0. Ardia itself is GPL-3.0.
