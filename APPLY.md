# Kali ARM64 (UTM / Apple Silicon) build — how to run it

This directory is a **patch set** for `tracelabs/tlosint-vm`. It adds a Kali
arm64 target alongside upstream's existing builds. Upstream's own ARM64 image is
Debian 13 (they migrated off Kali in 2026.05), which is exactly the "my system
looks different from the teacher's" problem this avoids.

The build needs an **arm64 Linux machine**. Free GitHub Actions `ubuntu-24.04-arm`
runners provide one; see "Why not locally" at the bottom.

---

## What you need to do

Everything below needs your GitHub account — that's the only part I can't do.

```bash
# 1. fork upstream (once)
# NOT --remote: that flag only applies when forking the repo you are already
# in. With a repository argument gh rejects it ("--remote flag is unsupported
# when a repository argument is provided"), and it is redundant anyway --
# --clone adds the parent as the "upstream" remote by itself.
gh repo fork tracelabs/tlosint-vm --clone
cd tlosint-vm
git remote -v          # origin = your fork, upstream = tracelabs

# 2. copy this patch set over the working tree
cp -r /path/to/tlosint-kali-arm64/. .

# 3. REQUIRED IF YOU COPIED FROM WINDOWS: restore the executable bit.
# NTFS cannot store it and neither can the zip, so every .sh lands as mode
# 100644. debos and the workflow invoke these directly, so the build dies with
# "exit code 126" (cannot execute) the moment it runs build-kali-arm64.sh.
git add -A
git update-index --chmod=+x \
  scripts/build-kali-arm64.sh \
  scripts/install-appimages.sh \
  scripts/install-eszkozok-clones.sh \
  scripts/install-kali-osint-packages.sh \
  scripts/install-launchers.sh \
  scripts/install-osint-tools-arm64.sh \
  scripts/place-desktop.sh \
  scripts/setup-firefox-profile.sh \
  scripts/setup-grub-efi-arm64.sh \
  overlays/tl-overlays/opt/tl/bashvalidator.sh \
  overlays/tl-overlays/opt/tl/fix-venvs.sh \
  overlays/tl-overlays/opt/tl/install-osint-tools.sh \
  overlays/tl-overlays/opt/tl/launchers/DialBack.sh \
  overlays/tl-overlays/opt/tl/launchers/Infoga.sh \
  overlays/tl-overlays/opt/tl/launchers/crosslinked.sh \
  overlays/tl-overlays/opt/tl/launchers/theHarvester.sh

# verify: every one of these must print 100755, not 100644
git ls-files -s scripts/*.sh | grep 100644 || echo "all scripts executable"

# 4. commit and push
git checkout -b kali-arm64
git commit -m "Add Kali arm64 (UTM/Apple Silicon) build target"
git push -u origin kali-arm64

# 5. workflow_dispatch only registers for workflows on the DEFAULT branch, so
# point the fork's default at this branch (keeps main a clean upstream mirror).
# Without this, `gh workflow list` is empty and the run below reports that no
# such workflow exists.
gh api -X PATCH repos/<you>/tlosint-vm -f default_branch=kali-arm64
gh workflow list          # build-kali-arm64 must appear

# 6. run the workflow (version tag defaults to "dev", disk size to 60GB)
gh workflow run build-kali-arm64.yml --ref kali-arm64 -f version=2026.12 -f size=60GB
gh run watch
```

Revert the default branch afterwards if you like:
`gh api -X PATCH repos/<you>/tlosint-vm -f default_branch=main`.

Note: enabling Actions on the fork is usually *not* needed — on a fork of a
public repo it is already `enabled: true`. Check with
`gh api repos/<you>/tlosint-vm/actions/permissions` before clicking anything.

Expect roughly 40–70 minutes; `timeout-minutes` is 350 so a slow run won't be
cut off.

The artifact is named after the version you passed — `tlosint-kali-arm64-dev`
if you passed none — and contains the qcow2 **compressed** (`.qcow2.zst`, or
`.qcow2.xz` if zstd is unavailable), because an uncompressed one exceeds
GitHub's artifact limits:

```bash
gh run download --name tlosint-kali-arm64-2026.12      # match the version you passed
zstd -d tlosint-kali-arm64-*.qcow2.zst                 # or: xz -d *.qcow2.xz
```

Then hand the decompressed `.qcow2` back here and I'll package it as a `.utm`
bundle and boot-test it with `qemu-system-aarch64`.

---

## What this patch set contains

| Path | Purpose |
|---|---|
| `tlosint-kali-arm64.yaml` | debos recipe: Kali arm64, GPT+ESP, UEFI, `grub-efi-arm64` |
| `Dockerfile.kali-arm64` | build container (debos + Kali keyring) |
| `.github/workflows/build-kali-arm64.yml` | runs on `ubuntu-24.04-arm`, privileged container (no `/dev/kvm` on the free runners) |
| `scripts/install-kali-osint-packages.sh` | Kali metapackages + OSINT tools from the archive |
| `scripts/install-osint-tools-arm64.sh` | runs **your own** `install-osint-tools.sh`, plus pipx and the Go toolset |
| `scripts/install-eszkozok-clones.sh` | the `~/Eszkozok` clones your installer doesn't cover |
| `scripts/install-appimages.sh` | Obsidian (.deb), Joplin (extracted AppImage), Mullvad Browser (arm64 tarball) |
| `scripts/setup-firefox-profile.sh` | clean profile seeded with the 211 OSINT bookmarks |
| `scripts/place-desktop.sh` | course content into `~`, launcher paths repointed for arm64 |
| `scripts/install-launchers.sh` | one typed command per tool (`/usr/local/bin` wrappers), desktop icons, menu entries, `osint-tools` cheat sheet |
| `scripts/setup-grub-efi-arm64.sh` | asserts `BOOTAA64.EFI` exists, or the image won't boot |
| `overlays/tl-overlays/opt/tl/` | your TL files: both CTF PDFs, TL-Vault, exercise images, launchers, `install-osint-tools.sh`, `fix-venvs.sh`, Firefox bookmarks |

All API keys were stripped at extraction time (`REDACTED`), and no teacher
material is included.

---

## Pre-flight checks already done (2026-12-02/03)

- **Every apt package name verified against the real kali-rolling arm64 index.**
  This caught `torbrowser-launcher`, which is amd64-only — and because
  `apt-get install` is atomic, that one name would have left *every* other tool
  uninstalled while the script printed a warning and carried on. Removed; the
  `tor` daemon is still installed and Mullvad Browser covers module 03.
- **`libfuse2` is gone from kali-rolling on both architectures** (only
  `libfuse3-4` remains), so AppImages cannot self-mount. They are extracted at
  build time instead. The x86 VM only still runs them because of a legacy
  `libfuse2t64` that can no longer be reinstalled.
- **pipx pinned to `python3.13`.** On 3.14 `ghunt` fails building `pillow`
  (no cp314 wheel, no jpeg headers) — this actually broke the x86 VM.
- **`install_pkgs()` degrades package-by-package**, tested with a deliberately
  bad name: the bad one is isolated and reported, the good ones still install.
- All scripts pass `bash -n`.
- **`spiderfoot` comes from the Kali archive, not the git clone.** The clone in
  `~/Eszkozok/spiderfoot` cannot run — `sf.py` imports `cherrypy` and its
  `requirements.txt` was never installed; its pins (`cryptography<4`, `lxml<5`,
  `networkx<2.7`) have no cp313/cp314 wheels. Kali's `spiderfoot` 4.0 is
  `Architecture: all`, so the amd64 and arm64 images get the identical package.
- **`~/go/bin` is put on `PATH` and symlinked into `/usr/local/bin`.** The six
  Go tools (`gau`, `katana`, `waybackurls`, `assetfinder`, `hakrawler`,
  `github-subdomains`) were installed there but nothing referenced the
  directory, so typing their names failed on the x86 VM too.
- `install-launchers.sh` never shadows a distro binary: it refuses any name
  that already resolves outside `/usr/local/bin`, which is what keeps Kali's
  own `metagoofil`, `sherlock`, `finalrecon` and `theHarvester` intact.
- At build time there is no session bus in the chroot, so the xfdesktop trust
  checksums cannot be pre-seeded; the executable bit is still set, and the
  script reports this rather than failing.

## Why not build locally

The host is x86_64 Windows with no WSL distro, no Docker and no KVM. An
emulated arm64 build (qemu-user + debootstrap + a full desktop install + pip
builds) would take the better part of a day and fail in ways that are hard to
attribute. The free ARM runners do it natively in under an hour.
