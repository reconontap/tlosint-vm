#!/bin/bash
# Seed a CLEAN Firefox profile.
#
# The x86 student image ships a 63 MB ~/.mozilla carrying the teacher's cookies,
# history and session state. That is deliberately NOT copied here. Instead we
# create a fresh profile and install the extensions declaratively, so every
# student starts from the same pristine browser.
set -eu

USERNAME="${1:-osint}"
HOME_DIR="/home/$USERNAME"
export DEBIAN_FRONTEND=noninteractive

# Extensions, by AMO slug -> the add-on ID Firefox stores them under.
# GHunt Companion is required by module 07; uBlock Origin and NoScript match
# the Mullvad Browser set documented in module 03.
install_ext() { # slug  addon-id  target-ext-dir
    local slug="$1" id="$2" dir="$3"
    local url="https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi"
    echo "INFO: extension $slug"
    wget -q --tries=3 --timeout=45 -O "${dir}/${id}.xpi" "$url" \
        || echo "WARN: could not fetch $slug"
}

# System-wide extension drop-in: applies to every profile, including new ones,
# which avoids hand-crafting profile internals.
EXT_DIR=/usr/lib/firefox-esr/distribution/extensions
install -d -m 0755 "$EXT_DIR"
install_ext ublock-origin  "uBlock0@raymondhill.net"                  "$EXT_DIR"
install_ext noscript       "{73a6fe31-595d-460b-a920-fcc0f8843232}"   "$EXT_DIR"
install_ext ghunt-companion "{5167bfe9-226b-4af9-acf9-8b61f5aae627}"  "$EXT_DIR"

# Sensible defaults for an OSINT research browser: no telemetry, no password
# manager prompts, don't restore sessions between runs.
PREF_DIR=/etc/firefox-esr
install -d -m 0755 "$PREF_DIR"
cat > "$PREF_DIR/syspref.js" <<'EOF'
// OSINT course defaults
pref("datareporting.healthreport.uploadEnabled", false);
pref("datareporting.policy.dataSubmissionEnabled", false);
pref("toolkit.telemetry.enabled", false);
pref("browser.newtabpage.activity-stream.feeds.telemetry", false);
pref("signon.rememberSignons", false);
pref("browser.startup.page", 1);
pref("browser.sessionstore.resume_from_crash", false);
pref("extensions.autoDisableScopes", 0);
EOF

# Make sure no profile data is inherited from the build.
rm -rf "$HOME_DIR/.mozilla" "$HOME_DIR/.cache/mozilla"
install -d -m 0700 -o "$USERNAME" -g "$USERNAME" "$HOME_DIR/.mozilla"

# ---------------------------------------------------------------------------
# Seed the 211 Trace Labs OSINT bookmarks.
#
# "Clean profile" must not mean "no bookmarks": the x86 VM's real value in the
# browser is its OSINT bookmark collection (company registers, DNS tools,
# Shodan, Intelx...), which students are expected to have. /opt/tl/firefox/
# places.sqlite is that collection already stripped of history, cookies and
# logins, taken from the sanitised student image.
# ---------------------------------------------------------------------------
SEED=/opt/tl/firefox/places.sqlite
PROFILE_DIR="$HOME_DIR/.mozilla/firefox/osint.default-esr"
if [ -f "$SEED" ]; then
    install -d -m 0700 "$PROFILE_DIR"
    install -m 0600 "$SEED" "$PROFILE_DIR/places.sqlite"
    cat > "$HOME_DIR/.mozilla/firefox/profiles.ini" <<EOF
[Install4F96D1932A9F858E]
Default=osint.default-esr
Locked=1

[Profile0]
Name=default-esr
IsRelative=1
Path=osint.default-esr
Default=1

[General]
StartWithLastProfile=1
Version=2
EOF
    echo "INFO: seeded profile with the OSINT bookmark collection"
    # Plain-HTML fallback the student can import by hand if a future Firefox
    # ever rejects the places.sqlite schema.
    if [ -f /opt/tl/firefox/bookmarks.html ]; then
        install -d -o "$USERNAME" -g "$USERNAME" "$HOME_DIR/Documents"
        install -m 0644 -o "$USERNAME" -g "$USERNAME" \
            /opt/tl/firefox/bookmarks.html "$HOME_DIR/Documents/osint-bookmarks.html"
        echo "INFO: bookmark HTML fallback -> ~/Documents/osint-bookmarks.html"
    fi
else
    echo "WARN: $SEED missing - profile will have NO OSINT bookmarks"
fi

chown -R "$USERNAME:$USERNAME" "$HOME_DIR/.mozilla"
echo "INFO: clean Firefox profile seeded; extensions staged in $EXT_DIR"
