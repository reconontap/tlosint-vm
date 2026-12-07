#!/bin/bash
# Install the Eszkozok toolset by running the course's OWN installer
# (overlays/tl-overlays/opt/tl/install-osint-tools.sh), so the ARM64 image
# matches the x86 VM tool-for-tool instead of being a re-implementation.
#
# Only the prerequisites and the arm64-specific caveats are handled here.
set -eu

USERNAME="${1:-osint}"
HOME_DIR="/home/$USERNAME"
export DEBIAN_FRONTEND=noninteractive

echo "INFO: prerequisites for the toolset"
apt-get update
# python3.13 is explicit and deliberate. Kali moved /usr/bin/python3 to 3.14,
# and several tool dependencies (notably pillow, which ghunt pulls in) have no
# cp314 wheels yet -- pipx then tries to build them from source and fails on
# missing jpeg headers. The course's own installer prefers python3.13 via
# find_python_ge_312(), so installing it keeps ARM identical to the x86 VMs.
# The -dev packages are the belt-and-braces path if a source build is needed.
apt-get install -y --no-install-recommends \
    git python3 python3-venv python3-pip pipx jq curl wget parallel \
    python3.13 python3.13-venv python3.13-dev \
    build-essential gcc make openssl ca-certificates \
    libjpeg-dev zlib1g-dev libfreetype-dev \
    golang-go chromium \
    libnss3 libcairo2 libgbm1 libdrm2 libxkbcommon0 \
    libpango-1.0-0 libxcomposite1 libxdamage1 libxfixes3 libxrandr2
apt-get clean

# Keep python3.13 from being autoremoved later: every tool venv is built
# against it, and losing it silently empties their site-packages.
apt-mark manual python3.13 python3.13-venv >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Playwright on arm64: Playwright does publish linux-arm64 browser builds, but
# if the download ever fails the course's installer already falls back with a
# warning. Point it at the distro chromium so DialBack/crosslinked still work.
# ---------------------------------------------------------------------------
echo "INFO: chromium fallback for playwright on arm64"
install -d -m 0755 /etc/profile.d
cat > /etc/profile.d/playwright-arm64.sh <<'EOF'
# If a playwright browser download failed at build time, fall back to the
# distro chromium rather than erroring at runtime.
if [ -z "${PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH:-}" ] && [ -x /usr/bin/chromium ]; then
    export PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH=/usr/bin/chromium
fi
EOF
chmod 0644 /etc/profile.d/playwright-arm64.sh

# ---------------------------------------------------------------------------
# Run the course's own installer, as the target user.
# ---------------------------------------------------------------------------
INSTALLER=/opt/tl/install-osint-tools.sh
if [ ! -f "$INSTALLER" ]; then
    echo "ERROR: $INSTALLER missing (overlay not applied?)" >&2
    exit 1
fi
install -m 0755 "$INSTALLER" "$HOME_DIR/install-osint-tools.sh"
chown "$USERNAME:$USERNAME" "$HOME_DIR/install-osint-tools.sh"

echo "INFO: running the course installer as $USERNAME"
# Non-interactive, and never let one failing tool abort the whole image build.
runuser -u "$USERNAME" -- bash -lc "cd ~ && PLAYWRIGHT_BROWSERS_PATH=0 bash ./install-osint-tools.sh --yes" \
    || echo "WARN: installer reported errors; see build log (image still usable)"

# ---------------------------------------------------------------------------
# pipx tools, matching the teacher VM (bbot, ghunt 2.3.4, maigret 0.6.3)
# ---------------------------------------------------------------------------
echo "INFO: pipx toolset"
# --python is required: without it pipx builds on 3.14 and ghunt dies building
# pillow from source. Verified on the x86 VMs 2026-12-02.
runuser -u "$USERNAME" -- bash -lc '
    set -e
    export PATH="$HOME/.local/bin:$PATH"
    pipx ensurepath >/dev/null 2>&1 || true
    PYBIN=/usr/bin/python3.13
    [ -x "$PYBIN" ] || PYBIN=$(command -v python3)
    for p in bbot ghunt maigret; do
        pipx install "$p" --python "$PYBIN" || echo "WARN: pipx $p failed"
    done
    echo "--- pipx result ---"
    pipx list 2>/dev/null | grep -E "package " || true
'

# ---------------------------------------------------------------------------
# go toolset.
#
# Module 06 p24 demonstrates four URL-collection tools in a pipeline --
#   echo "$target" | gau / waybackurls / hakrawler / katana
# -- and p20 links assetfinder and github-subdomains. Only gau was installed on
# the x86 VM, so the other four demos failed; all are built here.
# ---------------------------------------------------------------------------
echo "INFO: go toolset"
runuser -u "$USERNAME" -- bash -lc '
    export PATH="/usr/lib/go/bin:$PATH"
    export GOPATH="$HOME/go"
    for m in github.com/lc/gau/v2/cmd/gau \
             github.com/tomnomnom/waybackurls \
             github.com/tomnomnom/assetfinder \
             github.com/hakluke/hakrawler \
             github.com/gwen001/github-subdomains \
             github.com/projectdiscovery/katana/cmd/katana ; do
        n="${m##*/}"
        printf "  %-20s " "$n"
        if GOFLAGS=-mod=mod timeout 900 go install "${m}@latest" >/dev/null 2>&1 \
           && [ -x "$HOME/go/bin/$n" ]; then echo "ok"; else echo "WARN: failed"; fi
    done
'

# helper script shipped alongside the tools
if [ -f /opt/tl/bashvalidator.sh ]; then
    install -m 0755 -o "$USERNAME" -g "$USERNAME" \
        /opt/tl/bashvalidator.sh "$HOME_DIR/bashvalidator.sh"
fi

chown -R "$USERNAME:$USERNAME" "$HOME_DIR"
echo "INFO: toolset install finished"
