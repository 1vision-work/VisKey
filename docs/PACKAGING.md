# Package managers: Homebrew, Launchpad PPA, AUR

How VisKey gets into package managers, and the steps only the owner can do (accounts, keys, uploads).
Nothing in CI uploads to Launchpad or the AUR. Snap and Flatpak are not used: an IBus engine has to be
installed into the host system (`/usr/share/ibus/component`), which a sandboxed package cannot do.

| | Where | Built from | Who publishes |
| :--- | :--- | :--- | :--- |
| macOS | Homebrew tap [`1vision-work/homebrew-tap`](https://github.com/1vision-work/homebrew-tap) | the signed, notarized `.dmg` of the GitHub release | automatic (tap workflow) |
| Ubuntu 22.04 / 24.04 / 26.04, Linux Mint 21 / 22 | Launchpad PPA | `debian/` (this repository) | owner: `debuild -S` + `dput` |
| Arch Linux and derivatives | AUR package `ibus-viskey` | `packaging/aur/PKGBUILD` (release source tarball) | owner: `git push` to the AUR |

CI (`.github/workflows/packaging.yml`, on every push and weekly) builds the PPA source package for each
Ubuntu release in that release's container, builds and installs the binary package from it the way
Launchpad does, runs lintian, and builds the PKGBUILD in an Arch container, both from the published
release tarball and from the checkout. All three Linux packages must install the same files, modes and
bytes (`tests/test_linux_packaging.py`); the file list itself lives in `scripts/linux_install_tree.sh`
(release `.deb` and PPA) and in the PKGBUILD (which must also build older release tarballs).

## 1. Homebrew (macOS)

```bash
brew install --cask 1vision-work/tap/viskey@beta
```

* Own tap, not homebrew/cask: homebrew/cask only accepts apps whose GitHub repository has at least
  30 forks, 30 watchers or 75 stars. Once VisKey is there, the `viskey` cask can be submitted.
* Always give the full name. Since Homebrew 7, casks from a third-party tap load only once the tap
  is trusted; `brew install --cask 1vision-work/tap/<cask>` trusts that cask by itself, while
  `brew tap 1vision-work/tap` followed by `brew install --cask viskey@beta` is refused.
* Two casks, because VisKey only has pre-releases so far:
  * `viskey@beta` (now): follows the newest release, pre-release or stable.
  * `viskey`: stable releases only. The tap's bump workflow creates it the first time a non
    pre-release (1.1.0) has its `.dmg`. Both install `VisKey.app`, so they conflict with each other.
  This follows homebrew/cask's naming (`@beta` for pre-releases) and keeps `viskey` free for the
  stable app, so the plain name never installs a beta without the user asking for one.
* `auto_updates true`: Sparkle updates the app, and `brew upgrade` leaves it alone unless `--greedy`.
  `brew uninstall --cask --zap` also removes the settings (`org.viskey.inputmethod`), caches, HTTP
  storage, saved state and the login item (LaunchAgent).
* Updates of the cask: the tap's `bump.yml` runs every hour (and on demand), takes the newest release
  whose `VisKey-<version>-macOS.dmg` is fully uploaded, checks the SHA-256 against GitHub's digest, runs
  `brew style`, `brew audit` and a real install and `--zap` uninstall on a macOS runner, then commits
  to the tap with its own `GITHUB_TOKEN`. **No secret is needed.** `publish.sh` (written by
  `scripts/release_macos_signed.sh`) starts that workflow right after the upload, with the owner's
  own `gh` login. VisKey's CI cannot do it itself: a release created with `GITHUB_TOKEN` starts no
  other workflow, and the `.dmg` is uploaded later by `publish.sh`.
* GitHub turns off scheduled workflows of a public repository after 60 days without a commit. If
  the tap is quiet for that long, re-enable `bump` in its Actions tab.

## 2. Launchpad PPA (Ubuntu, Linux Mint)

The first upload needs a release tag that contains `debian/` (the first release after this
directory was added). For users, afterwards:

```bash
sudo add-apt-repository ppa:<launchpad-user>/viskey
sudo apt update && sudo apt install ibus-viskey
ibus restart
```

### 2.1 Once: account, GPG key, PPA

1. **Launchpad account.** Sign up at <https://login.launchpad.net> (Ubuntu One) and choose the
   Launchpad user name at <https://launchpad.net/~> (`datntpro` and `1vision` are free as of
   2026-12-11). The PPA address will be `ppa:<user>/viskey`. Under *Change details*, hide the email
   addresses if they should not be public.
2. **GPG key** (on the Mac; `brew install gnupg` if `gpg` is missing). A key sent to a keyserver is
   public for good, user IDs included, and cannot be deleted. So the user ID carries **no private
   email address**: use the GitHub noreply address that the packages already name as Maintainer.
   ```bash
   gpg --quick-generate-key "Ngô Tiến Đạt (1VISION) <12200750+datntpro@users.noreply.github.com>" rsa4096 cert 2y
   gpg --list-keys --keyid-format long 12200750+datntpro   # FPR = the 40-hex fingerprint
   # A separate signing subkey: only this one ever leaves the Mac (section 2.2).
   gpg --quick-add-key FPR rsa4096 sign 2y
   gpg --list-keys --keyid-format long --with-subkey-fingerprints FPR
                                    # SUBKEY = the id on the "sub rsa4096 ... [S]" line
   gpg --keyserver keyserver.ubuntu.com --send-keys FPR
   gpg --output viskey-revoke.asc --gen-revoke FPR         # keep offline, with a backup of the key
   ```
3. **Register the key on Launchpad:** <https://launchpad.net/~/+editpgpkeys>: paste the fingerprint
   (a few minutes after the upload to keyserver.ubuntu.com). Launchpad sends an encrypted message to
   the account's own (preferred) email address, which stays private if *Hide my email addresses* is
   on; save it to a file, run `gpg -d message.txt` and open the link inside. Trade-off, plainly: the
   noreply address cannot receive mail, so it can never be *verified* on Launchpad, and Launchpad
   lists it as an address that is not on the account. That does not matter for uploads: Launchpad
   accepts an upload when the signing key belongs to a PPA uploader, whatever the user IDs and the
   `Changed-By` address say, and it sends "Accepted"/"Rejected" mail to the signer's account address.
   If Launchpad ever refuses the key for its user ID, add a second user ID without an email
   (`gpg --quick-add-uid FPR "Ngô Tiến Đạt (1VISION)"`, send the key again) rather than a real address.
4. If Launchpad asks for it, sign the Ubuntu Code of Conduct (<https://launchpad.net/codeofconduct>).
5. **Create the PPA:** <https://launchpad.net/~/+activate-ppa>, URL `viskey`, display name `VisKey`,
   description e.g. "VisKey, Vietnamese input method (Telex and VNI) for IBus".

### 2.2 Each release: build, sign, upload

`scripts/build_debian_source.sh` builds one signed source upload per Ubuntu release (`debuild -S
-sa`) from one shared `ibus-viskey_<version>.orig.tar.gz` (`git archive` of the tag, byte-identical on
every run). Package versions: `1.1.0~beta.8-1~ubuntu22.04~ppa1`, `...~ubuntu24.04~ppa1`, `...~ubuntu26.04~ppa1`
(they sort before the final `1.1.0` and older Ubuntu before newer). The Mac has no `debuild`, so the
build runs in an Ubuntu container (any Ubuntu machine works the same way without Docker):

```bash
cd VisKey && git fetch --tags && git checkout v1.1.0-beta.8      # the release tag
# Only the signing subkey, still protected by its passphrase; the primary key stays on the Mac.
gpg --export-secret-subkeys --armor 'SUBKEY!' > ~/viskey-ppa-subkey.asc
docker run --rm -it -v "$PWD:/src" -v ~/viskey-ppa-subkey.asc:/key.asc:ro -w /src ubuntu:24.04 bash
```

Inside the container:

```bash
apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git devscripts debhelper dpkg-dev python3 gnupg dput
git config --global --add safe.directory /src
gpg --import /key.asc && export GPG_TTY=$(tty)
bash scripts/build_debian_source.sh -k 'SUBKEY!'                   # jammy noble resolute -> dist/ppa/
ls dist/ppa/*_source.changes
dput ppa:<launchpad-user>/viskey dist/ppa/ibus-viskey_1.1.0~beta.8-1~ubuntu22.04~ppa1_source.changes
dput ppa:<launchpad-user>/viskey dist/ppa/ibus-viskey_1.1.0~beta.8-1~ubuntu24.04~ppa1_source.changes
dput ppa:<launchpad-user>/viskey dist/ppa/ibus-viskey_1.1.0~beta.8-1~ubuntu26.04~ppa1_source.changes
exit
```

The container and its keyring are gone after `exit` (`--rm`). Then on the Mac:
`rm ~/viskey-ppa-subkey.asc`. On APFS (SSD) `rm -P` does not really overwrite anything, so treat the
export as possibly recoverable: that is why it is only the signing subkey and still
passphrase-protected. If the Mac is ever lost, revoke that subkey (`gpg --edit-key FPR`, `key 1`,
`revkey`, `save`, send the key again) and add a new one; the primary key and the Launchpad
registration stay. Launchpad emails "Accepted" per upload and builds within minutes to an hour
(<https://launchpad.net/~/+archive/ubuntu/viskey/+packages>).

* Keep `dist/ppa/`: an upload of the same version for another series must reuse the same orig
  tarball; the script refuses to overwrite one that differs.
* Same VisKey version again (packaging fix only): `-n 2` gives `...~ubuntu24.04~ppa2`.
* One series only: `bash scripts/build_debian_source.sh -k 'SUBKEY!' noble`.
* A new Ubuntu release: add its codename and number to `release_of` in the script and to the
  `ppa` matrix in `.github/workflows/packaging.yml`.

## 3. AUR (Arch Linux)

`packaging/aur/PKGBUILD` builds `ibus-viskey` from the GitHub release source tarball
(`/archive/refs/tags/<tag>.tar.gz`, SHA-256 pinned) and runs the engine tests in `check()`. pkgver is
the tag without "-" (`v1.1.0-beta.7` -> `1.1.0beta.7`), which pacman orders before `1.1.0`. The name
`ibus-viskey` is free on the AUR as of 2026-12-11. For users, afterwards: `yay -S ibus-viskey` (or
`git clone https://aur.archlinux.org/ibus-viskey.git && cd ibus-viskey && makepkg -si`), then
`ibus restart`.

### 3.1 Once: account and SSH key

1. Register at <https://aur.archlinux.org/register> (user name, email; tick *Hide Email Address*).
2. SSH key for AUR pushes only:
   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/aur -C "aur ibus-viskey"
   cat >> ~/.ssh/config <<'EOF'
   Host aur.archlinux.org
     IdentityFile ~/.ssh/aur
     User aur
   EOF
   pbcopy < ~/.ssh/aur.pub
   ```
   Paste it under *My Account* -> *SSH Public Key* (<https://aur.archlinux.org/account/>), enter the
   current password at the bottom and *Update*.
3. Create the package by cloning the (still empty) repository and pushing to it:
   ```bash
   git clone ssh://aur@aur.archlinux.org/ibus-viskey.git ~/aur-ibus-viskey
   ```

### 3.2 Each release

```bash
# In VisKey (through a PR as usual): point the PKGBUILD at the release and rewrite .SRCINFO.
bash packaging/aur/update.sh v1.1.0-beta.8
# After CI (job "AUR PKGBUILD") passed and the PR is merged:
cp packaging/aur/PKGBUILD packaging/aur/.SRCINFO ~/aur-ibus-viskey/
cd ~/aur-ibus-viskey
git add PKGBUILD .SRCINFO && git commit -m "Update to 1.1.0-beta.8" && git push origin master
```

The AUR accepts only the `master` branch and rejects a push whose `.SRCINFO` is missing or stale.
The PKGBUILD in this repository is already at `v1.1.0-beta.7` and can be pushed as the first version.
A PKGBUILD-only fix for the same release: `bash packaging/aur/update.sh <same tag> 2` (pkgrel 2).
