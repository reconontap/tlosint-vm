#!/bin/bash
# Clone the ~/Eszkozok tools that the course's own installer does NOT cover.
#
# install-osint-tools.sh handles theHarvester, Infoga, crosslinked, DialBack and
# ghunt. The x86 teacher/student VMs additionally carry the clones below, so the
# ARM64 image needs them to be the "almost exact copy" the course expects.
# Remotes verified against the teacher VM on 2026-12-02.
#
# Every venv is built with python3.13 on purpose -- see install-osint-tools-arm64.sh.
set -u

USERNAME="${1:-osint}"
HOME_DIR="/home/$USERNAME"
BASE="$HOME_DIR/Eszkozok"
export DEBIAN_FRONTEND=noninteractive

PYBIN=/usr/bin/python3.13
[ -x "$PYBIN" ] || PYBIN="$(command -v python3)"
echo "INFO: building Eszkozok venvs with $PYBIN ($($PYBIN -V 2>&1))"

install -d -o "$USERNAME" -g "$USERNAME" "$BASE"

# name|git url|venv dir name   (venv names match the x86 VMs exactly)
TOOLS="
blackbird|https://github.com/p1ngul1n0/blackbird|blackbird-venv
holehe|https://github.com/megadose/holehe.git|holehe-venv
xeuledoc|https://github.com/Malfrats/xeuledoc|xeuledoc-venv
Zehef|https://github.com/N0rz3/Zehef.git|zehef-venv
metagoofil|https://github.com/reconontap/metagoofil|metagoofil-venv
maigret|https://github.com/krishpranav/maigret|
utils|https://github.com/OrielOrielOriel/utils|
spiderfoot|https://github.com/smicallef/spiderfoot|
"
# maigret, utils and spiderfoot intentionally have no venv column: on the x86
# VMs they are plain clones (maigret is used through its pipx install).

echo "$TOOLS" | while IFS='|' read -r name url venv; do
    [ -n "$name" ] || continue
    dir="$BASE/$name"
    echo "=== $name ==="
    if [ -d "$dir/.git" ]; then
        echo "  already present, skipping clone"
    else
        if ! runuser -u "$USERNAME" -- git clone --depth 1 "$url" "$dir" 2>&1 | tail -2; then
            echo "  WARN: clone failed for $name"
            continue
        fi
    fi

    # tools without a venv column are plain script collections
    [ -n "$venv" ] || { echo "  (no venv needed)"; continue; }

    if ! runuser -u "$USERNAME" -- "$PYBIN" -m venv "$dir/$venv"; then
        echo "  WARN: venv creation failed for $name"
        continue
    fi
    runuser -u "$USERNAME" -- "$dir/$venv/bin/python" -m pip install -q --upgrade pip 2>&1 | tail -1

    if [ -f "$dir/requirements.txt" ]; then
        runuser -u "$USERNAME" -- "$dir/$venv/bin/pip" install -q -r "$dir/requirements.txt" 2>&1 | tail -3 \
            && echo "  deps ok" || echo "  WARN: deps for $name reported errors"
    elif [ -f "$dir/pyproject.toml" ] || [ -f "$dir/setup.py" ]; then
        runuser -u "$USERNAME" -- "$dir/$venv/bin/pip" install -q "$dir" 2>&1 | tail -3 \
            && echo "  package install ok" || echo "  WARN: package install for $name reported errors"
    else
        echo "  no requirements.txt / pyproject.toml"
    fi
done

# ---------------------------------------------------------------------------
# ctfr and findomain: linked from module 06 p20 as subdomain tools. Neither is
# in the Kali archive, so they are handled individually.
# ---------------------------------------------------------------------------
echo "=== ctfr (module 06 p20) ==="
CT="$BASE/ctfr"
if [ -d "$CT/.git" ]; then
    echo "  already cloned"
else
    runuser -u "$USERNAME" -- git clone --depth 1 https://github.com/UnaPibaGeek/ctfr "$CT" 2>&1 | tail -1
fi
if [ -f "$CT/requirements.txt" ]; then
    runuser -u "$USERNAME" -- "$PYBIN" -m venv "$CT/ctfr-venv" 2>/dev/null
    runuser -u "$USERNAME" -- "$CT/ctfr-venv/bin/pip" install -q --upgrade pip 2>&1 | tail -1
    runuser -u "$USERNAME" -- "$CT/ctfr-venv/bin/pip" install -q -r "$CT/requirements.txt" 2>&1 | tail -2 \
        && echo "  deps ok" || echo "  WARN: ctfr deps failed"
fi

echo "=== findomain (module 06 p20) ==="
if command -v findomain >/dev/null 2>&1; then
    echo "  already installed"
else
    # Pick by architecture -- the release also ships a linux-i386 zip, and a
    # loose pattern grabs that first (which is useless on arm64).
    case "$(uname -m)" in
        aarch64|arm64) WANT='findomain-aarch64\.zip$' ;;
        *)             WANT='findomain-linux\.zip$'   ;;
    esac
    URL=$(curl -fsSL https://api.github.com/repos/Findomain/Findomain/releases/latest \
          | grep -o '"browser_download_url": *"[^"]*"' | cut -d'"' -f4 \
          | grep -E "$WANT" | head -1)
    if [ -n "${URL:-}" ] && curl -fsSL -o /tmp/fd.zip "$URL" && unzip -oq /tmp/fd.zip -d /tmp/fd.d; then
        BIN=$(find /tmp/fd.d -type f -name 'findomain*' | head -1)
        [ -n "$BIN" ] && install -m 0755 "$BIN" /usr/local/bin/findomain \
            && echo "  installed ($(uname -m))" || echo "  WARN: binary missing in archive"
    else
        echo "  WARN: no findomain build for $(uname -m)"
    fi
    rm -rf /tmp/fd.zip /tmp/fd.d
fi

# The kali metagoofil package provides /usr/bin/metagoofil, which is a different
# thing from the reconontap fork clone above. Both exist on the x86 VMs.
echo "=== kali metagoofil package (/usr/bin/metagoofil) ==="
apt-get install -y --no-install-recommends metagoofil 2>&1 | tail -2 || echo "  WARN: metagoofil package unavailable"
apt-get clean

# Repair tool: a later `apt full-upgrade` (the image ships a `fullupdate` alias)
# can move /usr/bin/python3 to a new minor version. Venvs that symlink the
# unversioned python3 then run the new interpreter while their packages stay in
# lib/python3.13/site-packages -- every tool dies with ModuleNotFoundError.
# This happened on both x86 VMs on 2026-12-02; the script repoints them back.
if [ -f /opt/tl/fix-venvs.sh ]; then
    install -m 0755 -o "$USERNAME" -g "$USERNAME" \
        /opt/tl/fix-venvs.sh "$BASE/fix-venvs.sh"
    echo "INFO: venv repair tool -> ~/Eszkozok/fix-venvs.sh"
fi

chown -R "$USERNAME:$USERNAME" "$HOME_DIR"

echo
echo "INFO: Eszkozok contents now:"
ls -1 "$BASE" | sed 's/^/  /'
exit 0
