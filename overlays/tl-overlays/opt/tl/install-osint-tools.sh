#!/usr/bin/env bash
#
# install-osint-tools.sh
# ----------------------
# Install / replace four OSINT tools from the user's public reconontap forks,
# each in its own in-folder virtualenv named "<folder>-venv", and drop a
# per-tool launcher on the Desktop.
#
# Tools: theHarvester, Infoga, crosslinked, DialBack (from reconontap forks) — plus a
# pipx reinstall of ghunt (uninstall + install) to fix a commonly-broken tlosint ghunt.
# Run as the 'osint' user. sudo is used only to swap the system theHarvester.
#
# Environment overrides (also used for testing):
#   OSINT_BASE          base install dir           (default: /home/osint/Eszkozok)
#   OSINT_DESKTOP       Desktop dir for launchers  (default: xdg-user-dir DESKTOP)
#   OSINT_SKIP_SYSTEM=1 skip apt-remove + /usr/bin/theHarvester shim (no sudo)
#   OSINT_SKIP_BROWSERS=1 skip the Playwright Chromium download (~150 MB)
#   OSINT_TOOLS         space-separated allowlist to install only a subset, e.g.
#                       OSINT_TOOLS="theHarvester Infoga crosslinked ghunt" (default: all)
#
set -uo pipefail

# ------------------------------------------------------------------ config ---
OSINT_BASE="${OSINT_BASE:-/home/osint/Eszkozok}"
OSINT_DESKTOP="${OSINT_DESKTOP:-}"
OSINT_SKIP_SYSTEM="${OSINT_SKIP_SYSTEM:-0}"
OSINT_SKIP_BROWSERS="${OSINT_SKIP_BROWSERS:-0}"
OSINT_TOOLS="${OSINT_TOOLS:-}"   # allowlist subset; empty = all
FORK_BASE="https://github.com/reconontap"
OLD_INFOGA="/home/osint/Infoga"   # wrong-location copy to delete

case "${1:-}" in
  -h|--help)
    sed -n '2,20p' "$0"; exit 0;;
esac

# ----------------------------------------------------------------- logging ---
if [ -t 1 ]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'; C_BLU=$'\033[34m'; C_RST=$'\033[0m'
else
  C_RED=''; C_GRN=''; C_YEL=''; C_BLU=''; C_RST=''
fi
info(){ printf '%s[*]%s %s\n' "$C_BLU" "$C_RST" "$*"; }
ok(){   printf '%s[+]%s %s\n' "$C_GRN" "$C_RST" "$*"; }
warn(){ printf '%s[!]%s %s\n' "$C_YEL" "$C_RST" "$*" >&2; }
err(){  printf '%s[x]%s %s\n' "$C_RED" "$C_RST" "$*" >&2; }

declare -A STATUS   # tool -> OK | SKIP | FAIL
declare -A RUNCMD   # tool -> how to run it

# --------------------------------------------------------------- preflight ---
preflight(){
  local missing=()
  command -v git     >/dev/null 2>&1 || missing+=("git")
  command -v python3 >/dev/null 2>&1 || missing+=("python3")
  python3 -c 'import venv'     2>/dev/null || missing+=("python3-venv")
  python3 -c 'import ensurepip' 2>/dev/null || missing+=("python3-pip")
  if [ "${#missing[@]}" -gt 0 ]; then
    err "Missing prerequisites: ${missing[*]}"
    err "Install them first, e.g.:  sudo apt-get install -y ${missing[*]}"
    exit 1
  fi

  [ "$(id -u)" -eq 0 ] && warn "Running as root — tool dirs will be root-owned. Prefer running as 'osint'."

  if ! git ls-remote "$FORK_BASE/DialBack" >/dev/null 2>&1; then
    warn "Could not reach $FORK_BASE (network/proxy?). Continuing; clones may fail."
  fi

  if [ "$OSINT_SKIP_SYSTEM" != "1" ]; then
    if ! sudo -v 2>/dev/null; then
      warn "sudo unavailable — skipping the /usr/bin/theHarvester system swap."
      OSINT_SKIP_SYSTEM=1
    fi
  fi
}

# ----------------------------------------------------------------- helpers ---
clone_fresh(){ # url dir  (overwrite in place)
  local url="$1" dir="$2"
  if [ -e "$dir" ]; then info "Removing existing $dir"; rm -rf "$dir"; fi
  info "Cloning $url"
  git clone --depth 1 "$url" "$dir"
}

make_venv(){ # pybin venvdir
  local pybin="$1" venvdir="$2"
  info "Creating venv $venvdir (via $pybin)"
  "$pybin" -m venv "$venvdir" || return 1
  "$venvdir/bin/python" -m pip install --quiet --upgrade pip
}

find_python_ge_312(){
  local c
  for c in python3.13 python3.12 python3; do
    command -v "$c" >/dev/null 2>&1 || continue
    if "$c" -c 'import sys; sys.exit(0 if sys.version_info[:2] >= (3,12) else 1)' 2>/dev/null; then
      echo "$c"; return 0
    fi
  done
  return 1
}

playwright_chromium(){ # venvdir label required(yes/no)
  local venvdir="$1" label="$2" required="$3"
  [ "$OSINT_SKIP_BROWSERS" = "1" ] && { info "$label: skipping Chromium download (OSINT_SKIP_BROWSERS=1)"; return 0; }
  info "$label: downloading Chromium"
  if ! "$venvdir/bin/python" -m playwright install chromium; then
    if [ "$required" = "yes" ]; then
      warn "$label: Chromium download failed — run '$venvdir/bin/python -m playwright install chromium' later, or use a system chromium."
    else
      warn "$label: Chromium download failed — non-browser features still work."
    fi
  fi
}

# ------------------------------------------------------------------- tools ---
install_infoga(){
  local dir="$OSINT_BASE/Infoga" venv="$OSINT_BASE/Infoga/Infoga-venv"
  if [ -e "$OLD_INFOGA" ]; then info "Deleting old wrong-location copy $OLD_INFOGA"; rm -rf "$OLD_INFOGA"; fi
  clone_fresh "$FORK_BASE/Infoga" "$dir" || return 1
  make_venv python3 "$venv" || return 1
  info "Infoga: installing deps (colorama requests urllib3)"
  "$venv/bin/pip" install --quiet colorama requests urllib3 || return 1
  RUNCMD["Infoga"]="cd $dir && source Infoga-venv/bin/activate && python infoga.py --domain example.com --source all -v 2"
  return 0
}

install_crosslinked(){
  local dir="$OSINT_BASE/crosslinked" venv="$OSINT_BASE/crosslinked/crosslinked-venv"
  clone_fresh "$FORK_BASE/CrossLinked" "$dir" || return 1
  make_venv python3 "$venv" || return 1
  info "crosslinked: installing package (+browser extra)"
  if ! ( cd "$dir" && "$venv/bin/pip" install --quiet ".[browser]" ); then
    warn "crosslinked: package install failed; installing requirements + playwright directly"
    ( cd "$dir" && "$venv/bin/pip" install --quiet -r requirements.txt playwright ) || return 1
  fi
  playwright_chromium "$venv" "crosslinked" "no"
  RUNCMD["crosslinked"]="cd $dir && source crosslinked-venv/bin/activate && python crosslinked.py -h"
  return 0
}

install_theharvester(){
  local dir="$OSINT_BASE/theHarvester" venv="$OSINT_BASE/theHarvester/theHarvester-venv" pybin
  if ! pybin="$(find_python_ge_312)"; then
    warn "theHarvester needs Python >=3.12 (tried python3.13/3.12/3, none qualified). Skipping."
    return 2
  fi
  info "theHarvester: using $pybin ($("$pybin" --version 2>&1))"
  clone_fresh "$FORK_BASE/theHarvester" "$dir" || return 1
  make_venv "$pybin" "$venv" || return 1
  info "theHarvester: pip install . (pulls a large dependency tree)"
  ( cd "$dir" && "$venv/bin/pip" install --quiet . ) || return 1
  RUNCMD["theHarvester"]="$venv/bin/theHarvester -d example.com -b all"
  if [ "$OSINT_SKIP_SYSTEM" != "1" ]; then
    if theharvester_system_swap "$venv"; then
      RUNCMD["theHarvester"]="theHarvester -d example.com -b all   # global command (/usr/bin shim)"
    else
      warn "theHarvester: system swap failed; use the venv/launcher instead."
    fi
  fi
  return 0
}

theharvester_system_swap(){ # venvdir
  local venv="$1" target="/usr/bin/theHarvester" pkg
  if [ -e "$target" ] && dpkg -S "$target" >/dev/null 2>&1; then
    pkg="$(dpkg -S "$target" 2>/dev/null | cut -d: -f1 | head -1)"
    if [ -n "$pkg" ]; then
      info "Removing dpkg package '$pkg' that owns $target"
      sudo apt-get remove -y "$pkg" || warn "apt-get remove failed; overwriting $target directly"
    fi
  fi
  info "Writing shim $target -> fork venv"
  sudo tee "$target" >/dev/null <<EOF || return 1
#!/usr/bin/env bash
# theHarvester shim -> reconontap fork venv (generated by install-osint-tools.sh)
exec "$venv/bin/theHarvester" "\$@"
EOF
  sudo chmod +x "$target" || return 1
  ok "Global 'theHarvester' now runs the fork"
}

install_dialback(){
  local dir="$OSINT_BASE/DialBack" venv="$OSINT_BASE/DialBack/DialBack-venv"
  clone_fresh "$FORK_BASE/DialBack" "$dir" || return 1
  make_venv python3 "$venv" || return 1
  info "DialBack: installing deps (requirements.txt)"
  ( cd "$dir" && "$venv/bin/pip" install --quiet -r requirements.txt ) || return 1
  playwright_chromium "$venv" "DialBack" "yes"
  RUNCMD["DialBack"]="cd $dir && source DialBack-venv/bin/activate && python dialback.py +3613382122"
  return 0
}

# --------------------------------------------------------------- launchers ---
launcher_meta(){ # key -> workdir|venvname|example
  case "$1" in
    Infoga)       echo "$OSINT_BASE/Infoga|Infoga-venv|python infoga.py --domain example.com --source all -v 2";;
    crosslinked)  echo "$OSINT_BASE/crosslinked|crosslinked-venv|python crosslinked.py -h   # see USAGE.md for engines/proxies";;
    theHarvester) echo "$OSINT_BASE/theHarvester|theHarvester-venv|theHarvester -d example.com -b all";;
    DialBack)     echo "$OSINT_BASE/DialBack|DialBack-venv|python dialback.py +3613382122";;
  esac
}

make_launchers(){
  local ldir="$OSINT_BASE/launchers" desk="$OSINT_DESKTOP"
  mkdir -p "$ldir"
  if [ -z "$desk" ]; then
    desk="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
    [ -z "$desk" ] && desk="$HOME/Desktop"
  fi
  mkdir -p "$desk"
  info "Launchers -> $ldir ; Desktop icons -> $desk"

  local name meta workdir venvname example rc sh desktop
  for name in Infoga crosslinked theHarvester DialBack; do
    [ "${STATUS[$name]:-}" = "OK" ] || continue
    meta="$(launcher_meta "$name")"
    workdir="${meta%%|*}"; meta="${meta#*|}"
    venvname="${meta%%|*}"; example="${meta#*|}"

    rc="$ldir/${name}.rc"; sh="$ldir/${name}.sh"; desktop="$desk/osint-${name}.desktop"

    cat > "$rc" <<EOF
[ -f "\$HOME/.bashrc" ] && source "\$HOME/.bashrc"
source "$workdir/$venvname/bin/activate"
cd "$workdir"
echo
echo "== $name  (venv '$venvname' active) =="
echo "Dir: $workdir"
echo "Example: $example"
echo
EOF

    cat > "$sh" <<EOF
#!/usr/bin/env bash
# Launcher for $name — interactive shell with its venv active.
exec bash --rcfile "$rc" -i
EOF
    chmod +x "$sh"

    cat > "$desktop" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=OSINT: $name
Comment=Run $name in its dedicated venv
Exec=$sh
Terminal=true
Icon=utilities-terminal
Categories=Utility;Security;
EOF
    chmod +x "$desktop"
    command -v gio >/dev/null 2>&1 && gio set "$desktop" metadata::trusted true >/dev/null 2>&1 || true
  done
}

# ------------------------------------------------------------------- ghunt ---
# ghunt ships on tlosint via pipx but frequently breaks; reinstall it cleanly.
fix_ghunt(){
  if ! command -v pipx >/dev/null 2>&1; then
    warn "ghunt: pipx not found — skipping (install it, e.g. 'sudo apt-get install -y pipx')"
    return 2
  fi
  info "ghunt: reinstalling via pipx (uninstall + install)"
  pipx uninstall ghunt >/dev/null 2>&1 || true
  pipx install ghunt || return 1
  RUNCMD["ghunt"]="ghunt login    # then: ghunt email <address>"
  return 0
}

# ----------------------------------------------------------------- summary ---
print_summary(){
  local name s anyfail=0
  echo
  printf '%s================= SUMMARY =================%s\n' "$C_BLU" "$C_RST"
  for name in theHarvester Infoga crosslinked DialBack ghunt; do
    s="${STATUS[$name]:-?}"
    case "$s" in
      OK)   printf '  %s%-13s OK%s\n'   "$C_GRN" "$name" "$C_RST";;
      SKIP) printf '  %s%-13s SKIP%s\n' "$C_YEL" "$name" "$C_RST";;
      "?")  printf '  %-13s -  (not selected)\n' "$name";;
      *)    printf '  %s%-13s FAIL%s\n' "$C_RED" "$name" "$C_RST"; anyfail=1;;
    esac
  done
  echo
  echo "Run commands:"
  for name in theHarvester Infoga crosslinked DialBack ghunt; do
    [ "${STATUS[$name]:-}" = "OK" ] && printf '  %-13s %s\n' "$name" "${RUNCMD[$name]:-}"
  done
  echo
  echo "Desktop launchers created (per tool). On XFCE, right-click an icon ->"
  echo "'Allow Launching' the first time. Wrappers live in $OSINT_BASE/launchers/."
  [ "$OSINT_SKIP_BROWSERS" = "1" ] && echo "NOTE: Chromium download was skipped; DialBack needs it (playwright install chromium)."
  echo "If a Playwright browser fails to launch, run: sudo <venv>/bin/playwright install-deps"
  echo
  [ "$anyfail" = "1" ] && return 1 || return 0
}

# -------------------------------------------------------------------- main ---
main(){
  info "OSINT tools installer  |  base: $OSINT_BASE  |  forks: $FORK_BASE"
  preflight
  mkdir -p "$OSINT_BASE" || { err "Cannot create $OSINT_BASE"; exit 1; }

  local name fn rc
  for pair in "theHarvester:install_theharvester" "Infoga:install_infoga" \
              "crosslinked:install_crosslinked" "DialBack:install_dialback"; do
    name="${pair%%:*}"; fn="${pair#*:}"
    if [ -n "$OSINT_TOOLS" ] && [[ " $OSINT_TOOLS " != *" $name "* ]]; then continue; fi
    printf '\n%s==== %s ====%s\n' "$C_BLU" "$name" "$C_RST"
    "$fn"; rc=$?
    if   [ "$rc" -eq 0 ]; then STATUS["$name"]="OK";   ok "$name installed"
    elif [ "$rc" -eq 2 ]; then STATUS["$name"]="SKIP"; warn "$name skipped"
    else                       STATUS["$name"]="FAIL"; err "$name failed"
    fi
  done

  if [ -z "$OSINT_TOOLS" ] || [[ " $OSINT_TOOLS " == *" ghunt "* ]]; then
    printf '\n%s==== ghunt ====%s\n' "$C_BLU" "$C_RST"
    fix_ghunt; rc=$?
    if   [ "$rc" -eq 0 ]; then STATUS["ghunt"]="OK";   ok "ghunt reinstalled"
    elif [ "$rc" -eq 2 ]; then STATUS["ghunt"]="SKIP"; warn "ghunt skipped"
    else                       STATUS["ghunt"]="FAIL"; err "ghunt failed"
    fi
  fi

  make_launchers
  print_summary
}

main "$@"
