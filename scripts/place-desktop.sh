#!/bin/bash
# Move the course content from /opt/tl into the user's home.
#
# This runs AFTER create-user.sh because debos' overlay action fires before the
# home directory exists (same constraint tracelabs/tlosint-vm documents).
set -eu

USERNAME="${1:-osint}"
HOME_DIR="/home/$USERNAME"
SRC=/opt/tl

[ -d "$SRC" ] || { echo "ERROR: $SRC missing (overlay not applied)"; exit 1; }

install -d -m 0755 -o "$USERNAME" -g "$USERNAME" "$HOME_DIR/Desktop"
install -d -m 0755 -o "$USERNAME" -g "$USERNAME" "$HOME_DIR/Eszkozok"

# ---- Desktop: TL guides, Obsidian vault, launchers, M07 homework images ----
if [ -d "$SRC/desktop" ]; then
    cp -a "$SRC/desktop/." "$HOME_DIR/Desktop/"
fi

# ---- tool launchers ----
if [ -d "$SRC/launchers" ]; then
    install -d -m 0755 "$HOME_DIR/Eszkozok/launchers"
    cp -a "$SRC/launchers/." "$HOME_DIR/Eszkozok/launchers/"
    chmod 0755 "$HOME_DIR/Eszkozok/launchers/"*.sh 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
# Repoint launchers that hardcode x86 AppImage paths.
#
# The overlay's Joplin.desktop and obsidian.desktop come from the x86 VM, where
# both apps are AppImages sitting in $HOME:
#     Exec=/home/osint/Joplin-3.5.12.AppImage
#     Exec=/home/osint/Obsidian.AppImage
# On arm64 neither file exists: Joplin is extracted to /opt/apps/joplin (wrapper
# at /usr/local/bin/joplin) and Obsidian is installed from a .deb (/usr/bin/
# obsidian). Left alone, both Desktop icons are dead on arm64.
# ---------------------------------------------------------------------------
fix_exec() { # desktop-file  candidate...
    local f="$1"; shift
    [ -f "$f" ] || return 0
    local cur bin
    cur="$(sed -n 's/^Exec=//p' "$f" | head -1)"
    bin="${cur%% *}"
    [ -n "$bin" ] || return 0
    # only rewrite when the current target really is missing
    if [ -x "$bin" ]; then
        echo "INFO: $(basename "$f") -> $bin (unchanged)"
        return 0
    fi
    local cand
    for cand in "$@"; do
        if command -v "$cand" >/dev/null 2>&1 || [ -x "$cand" ]; then
            local resolved
            resolved="$(command -v "$cand" 2>/dev/null || echo "$cand")"
            sed -i "s|^Exec=.*|Exec=$resolved|" "$f"
            echo "INFO: $(basename "$f") repointed: $bin -> $resolved"
            return 0
        fi
    done
    # Nothing can run it, so REMOVE it rather than leaving an icon that does
    # nothing when a student double-clicks. Joplin legitimately lands here:
    # upstream ships no Linux arm64 build.
    rm -f "$f"
    echo "WARN: $(basename "$f") removed -- Exec target '$bin' missing and no replacement available"
}

fix_exec "$HOME_DIR/Desktop/Joplin.desktop"   joplin /opt/apps/joplin/AppRun
fix_exec "$HOME_DIR/Desktop/obsidian.desktop" obsidian /opt/apps/obsidian/AppRun /usr/local/bin/obsidian
fix_exec "$HOME_DIR/Desktop/mullvad-browser.desktop" \
         mullvad-browser /opt/apps/mullvad-browser/Browser/start-mullvad-browser

# .desktop files must be executable and trusted or Xfce shows "untrusted launcher"
find "$HOME_DIR/Desktop" -name '*.desktop' -exec chmod 0755 {} \; 2>/dev/null || true
if command -v gio >/dev/null 2>&1; then
    for f in "$HOME_DIR/Desktop"/*.desktop; do
        [ -e "$f" ] || continue
        runuser -u "$USERNAME" -- gio set "$f" metadata::trusted true 2>/dev/null || true
    done
fi

# ---- shell customisations (keys already stripped to REDACTED at extract time) ----
# Appended, not overwritten, so Kali's own zshrc stays intact.
if [ -f "$SRC/shell/zshrc.custom" ]; then
    {
        echo ""
        echo "# ---- OSINT course additions ----"
        cat "$SRC/shell/zshrc.custom"
    } >> "$HOME_DIR/.zshrc"
fi
if [ -f "$SRC/shell/bashrc.custom" ]; then
    {
        echo ""
        echo "# ---- OSINT course additions ----"
        cat "$SRC/shell/bashrc.custom"
    } >> "$HOME_DIR/.bashrc"
fi

# The x86 shell snippet aliases joplin to an AppImage in $HOME. Joplin has no
# Linux arm64 build, so that alias would shadow nothing and just fail; drop it
# rather than ship a command that errors.
for rc in "$HOME_DIR/.zshrc" "$HOME_DIR/.bashrc"; do
    [ -f "$rc" ] || continue
    if grep -q '^alias joplin=' "$rc" && ! command -v joplin >/dev/null 2>&1; then
        sed -i '/^alias joplin=/d' "$rc"
        echo "INFO: removed the joplin alias from $(basename "$rc") (not installable on arm64)"
    fi
done

# zsh is the shell on the x86 VM; match it
chsh -s /usr/bin/zsh "$USERNAME" 2>/dev/null || true

chown -R "$USERNAME:$USERNAME" "$HOME_DIR"

echo "INFO: Desktop contents:"
ls -1 "$HOME_DIR/Desktop" || true
