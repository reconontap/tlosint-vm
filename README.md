# TLOSINT VM — Kali Rolling ARM64 for Apple Silicon / UTM

A near-exact ARM64 port of the course's customised Trace Labs OSINT VM, so students
on M-series Macs get the same Kali environment as everyone else instead of
installing from an ISO.

## Why this exists

- Apple Silicon cannot *virtualise* x86 — only emulate it. Running the existing
  x86 OVA under UTM means software emulation: multi-minute boots and a sluggish
  browser. Unusable for a browser-heavy OSINT course.
- Trace Labs publishes an ARM64 image, but it is **Debian**, not Kali, and it
  ships without the OSINT toolset.
- So: build Kali ARM64 ourselves, with the course's own customisations on top.

## How to apply this

These files are a **patch set on top of a fork of `tracelabs/tlosint-vm`**, not a
standalone repo. Forking means the generic build plumbing (`preseed.sh`,
`install-standard-packages.sh`, `install-desktop.sh`, `create-user.sh`,
`create-swapfile.sh`, `finish-install.sh`, `cleanup-*.sh`, `export-qemu.sh`)
is reused as-is and stays in sync upstream.

```sh
gh repo fork tracelabs/tlosint-vm --clone
cd tlosint-vm
# copy these files in, then:
git add . && git commit -m "Add Kali arm64 (UTM) build" && git push
```

Then run the **build-kali-arm64** workflow (Actions → Run workflow). The qcow2
lands as a build artifact.

### Files added by this patch set

| Path | Purpose |
|---|---|
| `tlosint-kali-arm64.yaml` | debos recipe — Kali arm64, GPT+ESP, EFI boot |
| `Dockerfile.kali-arm64` | builder image (Debian + debos + Kali keyring) |
| `scripts/build-kali-arm64.sh` | debos invocation |
| `scripts/setup-grub-efi-arm64.sh` | `grub-install --target=arm64-efi --removable` |
| `scripts/install-osint-tools-arm64.sh` | runs the course's own `install-osint-tools.sh` + pipx/go |
| `scripts/install-appimages.sh` | Obsidian / Joplin / Mullvad Browser, arm64 builds |
| `scripts/place-desktop.sh` | moves course content into `~` after user creation |
| `scripts/install-launchers.sh` | one typed command per tool + desktop icons + `osint-tools` cheat sheet |
| `overlays/tl-overlays/opt/tl/**` | the course content itself |
| `.github/workflows/build-kali-arm64.yml` | CI on `ubuntu-24.04-arm` |

## The three things that actually differ from amd64

1. **No BIOS.** arm64 is UEFI-only, so the image is GPT with an EFI System
   Partition and `grub-efi-arm64`, not msdos + `grub-pc`. GRUB is installed
   `--removable` (`/EFI/BOOT/BOOTAA64.EFI`) because a fresh UTM VM has no NVRAM
   boot entry to point at a vendor path.
2. **No KVM on the runner.** GitHub's hosted arm64 runners don't expose
   `/dev/kvm` ([actions/runner-images#14062]), so debos can't use its
   fakemachine backend. We run it `--disable-fakemachine` as root in a
   `--privileged` container with `/dev` bind-mounted — the same approach
   Trace Labs uses for its Debian arm64 build. The runner is native arm64, so
   there is no emulation penalty.
3. **`libfuse2` is gone from Kali** (both architectures — not an ARM issue).
   AppImages can't self-mount, so Joplin is extracted at build time and run via
   its `AppRun`.

[actions/runner-images#14062]: https://github.com/actions/runner-images/issues/14062

## Every tool starts from one typed word

`install-launchers.sh` generates, from a single table, for each tool the course
covers:

- a `/usr/local/bin` wrapper, so `holehe` works instead of
  `~/Eszkozok/holehe/holehe-venv/bin/holehe` — wrappers rather than shell
  aliases, because an alias does not work from a `.desktop` file, a script, or
  under `sudo`
- a desktop icon for the tools that need an environment prepared (venv
  activated, correct working directory), matching the image's existing
  `~/Eszkozok/launchers/<tool>.sh` + `.rc` convention
- an Applications-menu entry for *every* tool, prefixed `OSINT:`
- an `osint-tools` command printing the command-and-example cheat sheet

It refuses to take a name that already resolves outside `/usr/local/bin`, so
Kali's own `metagoofil`, `sherlock`, `finalrecon` and `theHarvester` are never
shadowed.

## Known difference from the x86 image: no Joplin

Joplin publishes **no Linux arm64 build**. Verified against release v3.7.24:
the only Linux assets are `Joplin-<ver>.AppImage` and `Joplin-<ver>.deb`, both
x86_64; every `arm64` asset is macOS (`.DMG`, `.pkg`, `.zip`).

So this image ships without Joplin, and the build removes its desktop launcher
and the `joplin` shell alias rather than leaving references that fail. Obsidian
*is* available on arm64 and carries the course's `TL-Vault`, which is where the
material actually lives.

If Joplin parity ever matters, the only credible route is Flathub
(`net.cozic.joplin_desktop`, which does build for aarch64) at the cost of
pulling the Flatpak runtime into the image. Third-party arm64 AppImage rebuilds
are not trustworthy for a student image and the npm CLI is a different program.

## Deliberately excluded

Never baked into the image:

- Credentials and state: `.zshrc` API keys (shipped as `REDACTED`, matching the
  M05 slides), `.zsh_history`, `.recon-ng`, `.malfrats`, `.ssh`, keyrings,
  `.mozilla`, `.google-cookie`, `.maltego`
- Teacher/personal material: `Barna.jpg`, `Projects/`, `reports/`
- Demo leftovers: `alverad_*`, `kimenet*/`, `emails.txt`, `testuser*.txt`,
  and the `metagoofil/alverad_meta/` corpus of third-party corporate PDFs

The browser ships as a **fresh profile** with extensions reinstalled
declaratively — no cookies, history or sessions.

## Defaults

`osint` / `osint` · hostname `tlosint` · Xfce · zsh · 60 GB sparse disk ·
`Europe/Budapest`
