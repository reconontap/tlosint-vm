#!/bin/bash
# Install the GUI apps the course relies on, using genuine arm64 builds.
#
# Three gotchas this handles:
#  1. AppImage self-mounting needs FUSE 2, and kali-rolling no longer carries it
#     on EITHER architecture -- the archive has only libfuse3-4 (verified against
#     the arm64 and amd64 package indexes, 2026-12-02). The existing x86 VM still
#     runs AppImages only because a legacy libfuse2t64 is installed there from an
#     older release; it cannot be reinstalled. So we extract AppImages at build
#     time and run the extracted binary, which needs no FUSE at all.
#  2. Mullvad Browser only gained official Linux arm64 builds in 16.0 (Nov 2026)
#     and is NOT a Kali package -- it comes from Mullvad's own release tarball.
#  3. Obsidian and Joplin publish separate arm64 artifacts; the amd64 ones that
#     the x86 VM uses will not run here.
set -eu

USERNAME="${1:-osint}"
HOME_DIR="/home/$USERNAME"
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y --no-install-recommends wget ca-certificates tar xz-utils jq unzip
apt-get clean

install -d -m 0755 /opt/apps

fetch() { # url dest
    echo "INFO: fetching $1"
    wget -q --tries=3 --timeout=60 -O "$2" "$1" || { echo "WARN: failed $1"; return 1; }
}

# Authenticated when a token is available. Unauthenticated api.github.com is
# limited to 60 requests/hour PER IP, shared by every job on that runner, so
# these lookups quietly returned a rate-limit JSON body with no .assets --
# which looked indistinguishable from "no arm64 build exists" and silently
# skipped Obsidian and Joplin. Failures are now reported with their HTTP body.
GH_API_HDR=""
if [ -n "${GITHUB_TOKEN:-}" ]; then
    GH_API_HDR="--header=Authorization: Bearer $GITHUB_TOKEN"
    echo "INFO: using an authenticated GitHub API token for asset lookups"
else
    echo "WARN: no GITHUB_TOKEN; asset lookups may be rate-limited"
fi

gh_release_json() { # repo -> json on stdout
    if [ -n "$GH_API_HDR" ]; then
        wget -qO- "$GH_API_HDR" "https://api.github.com/repos/$1/releases/latest"
    else
        wget -qO- "https://api.github.com/repos/$1/releases/latest"
    fi
}

latest_gh() { # repo  pattern  -> asset url
    json="$(gh_release_json "$1" || true)"
    if [ -z "$json" ]; then
        echo "WARN: no response from the GitHub API for $1" >&2
        return 1
    fi
    if ! printf '%s' "$json" | jq -e '.assets' >/dev/null 2>&1; then
        echo "WARN: GitHub API returned no asset list for $1:" >&2
        printf '%s' "$json" | head -c 300 >&2; echo >&2
        return 1
    fi
    printf '%s' "$json" \
      | jq -r --arg p "$2" '.assets[] | select(.name|test($p)) | .browser_download_url' \
      | head -1
}

# ---------------------------------------------------------------- Obsidian
# Obsidian publishes NO arm64 .deb -- checked against the live release: v1.15.1
# offers only Obsidian-<ver>-arm64.AppImage and obsidian-<ver>-arm64.tar.gz.
# The earlier 'arm64\.deb$' pattern therefore matched nothing. The tarball is
# the better of the two here: libfuse2 is gone from kali-rolling so an AppImage
# would have to be extracted anyway, and the tarball is already unpacked.
if URL=$(latest_gh obsidianmd/obsidian-releases 'arm64\.tar\.gz$') && [ -n "$URL" ]; then
    if fetch "$URL" /tmp/obsidian-arm64.tar.gz; then
        rm -rf /opt/apps/obsidian
        install -d /opt/apps/obsidian
        tar -xzf /tmp/obsidian-arm64.tar.gz -C /opt/apps/obsidian --strip-components=1 \
            || echo "WARN: obsidian extract failed"
        rm -f /tmp/obsidian-arm64.tar.gz
        OBS_BIN="$(find /opt/apps/obsidian -maxdepth 1 -type f -name obsidian | head -1)"
        if [ -n "${OBS_BIN:-}" ] && [ -x "$OBS_BIN" ]; then
            cat > /usr/local/bin/obsidian <<EOF
#!/bin/sh
exec "$OBS_BIN" "\$@"
EOF
            chmod 0755 /usr/local/bin/obsidian
            echo "INFO: obsidian -> $OBS_BIN"
        else
            echo "WARN: no obsidian binary inside the tarball"
        fi
    fi
else
    echo "WARN: could not resolve an Obsidian arm64 tarball"
fi

# ---------------------------------------------------------------- Joplin
# Joplin has NO Linux arm64 build. Verified against release v3.7.24: the only
# Linux assets are Joplin-<ver>.AppImage and Joplin-<ver>.deb, both x86_64;
# every arm64 asset is macOS (.DMG/.pkg/.zip). So this is an upstream gap, not
# a pattern bug, and there is nothing to install.
#
# Deliberately NOT worked around with a third-party arm64 build (untrusted) or
# the npm CLI (different program). place-desktop.sh removes the dead launcher
# and the x86 shell alias so the image carries no broken references, and the
# course's own notes live in the Obsidian TL-Vault, which does work here.
echo "INFO: skipping Joplin -- upstream publishes no Linux arm64 build"
echo "INFO: (Obsidian covers note-taking on this image; see README)"

# ---------------------------------------------------------------- Mullvad Browser
# arm64 tarball, official since 16.0. Not in any apt repo.
MB_URL=$(wget -qO- "https://api.github.com/repos/mullvad/mullvad-browser/releases/latest" \
          | jq -r '.assets[] | select(.name|test("linux-aarch64.*\\.tar\\.xz$")) | .browser_download_url' \
          | head -1 || true)
if [ -n "${MB_URL:-}" ] && fetch "$MB_URL" /tmp/mb.tar.xz; then
    rm -rf /opt/apps/mullvad-browser
    install -d /opt/apps/mullvad-browser
    tar -xJf /tmp/mb.tar.xz -C /opt/apps/mullvad-browser --strip-components=1 \
        || echo "WARN: mullvad extract failed"
    rm -f /tmp/mb.tar.xz
    if [ -x /opt/apps/mullvad-browser/Browser/start-mullvad-browser ]; then
        cat > /usr/local/bin/mullvad-browser <<'EOF'
#!/bin/sh
exec /opt/apps/mullvad-browser/Browser/start-mullvad-browser --detach "$@"
EOF
        chmod 0755 /usr/local/bin/mullvad-browser
    fi
else
    echo "WARN: no Mullvad Browser arm64 tarball found (needs >= 16.0)"
fi

chown -R root:root /opt/apps
echo "INFO: installed GUI apps:"
ls -1 /opt/apps 2>/dev/null || true
