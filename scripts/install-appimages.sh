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

latest_gh() { # repo  pattern  -> asset url
    wget -qO- "https://api.github.com/repos/$1/releases/latest" \
      | jq -r --arg p "$2" '.assets[] | select(.name|test($p)) | .browser_download_url' \
      | head -1
}

# ---------------------------------------------------------------- Obsidian
# Obsidian ships an arm64 AppImage and an arm64 .deb; the .deb is cleaner.
if URL=$(latest_gh obsidianmd/obsidian-releases 'arm64\.deb$') && [ -n "$URL" ]; then
    if fetch "$URL" /tmp/obsidian-arm64.deb; then
        apt-get install -y /tmp/obsidian-arm64.deb || echo "WARN: obsidian deb failed"
        rm -f /tmp/obsidian-arm64.deb
    fi
else
    echo "WARN: no Obsidian arm64 .deb found"
fi

# ---------------------------------------------------------------- Joplin
# Joplin is AppImage-only on Linux. Extract it (no libfuse2 available) and
# expose a launcher that runs the extracted AppRun.
if URL=$(latest_gh laurent22/joplin 'arm64\.AppImage$') && [ -n "$URL" ]; then
    if fetch "$URL" /tmp/joplin-arm64.AppImage; then
        chmod +x /tmp/joplin-arm64.AppImage
        ( cd /opt/apps && /tmp/joplin-arm64.AppImage --appimage-extract >/dev/null 2>&1 \
            && rm -rf /opt/apps/joplin && mv squashfs-root /opt/apps/joplin ) \
            || echo "WARN: joplin extract failed"
        rm -f /tmp/joplin-arm64.AppImage
        if [ -x /opt/apps/joplin/AppRun ]; then
            cat > /usr/local/bin/joplin <<'EOF'
#!/bin/sh
exec /opt/apps/joplin/AppRun "$@"
EOF
            chmod 0755 /usr/local/bin/joplin
        fi
    fi
else
    echo "WARN: no Joplin arm64 AppImage found"
fi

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
