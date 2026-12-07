#!/usr/bin/env bash
# fix_venvs.sh
# ------------
# Kali 2026.3 moved /usr/bin/python3 from 3.13 -> 3.14. Tool venvs whose
# bin/python3 symlink points at the UNVERSIONED /usr/bin/python3 now run 3.14
# and can no longer see their own lib/python3.13/site-packages (0 packages
# visible -> every tool dies with ModuleNotFoundError).
#
# Fix: repoint each venv's interpreter symlinks at the absolute, VERSIONED
# interpreter that pyvenv.cfg already records as its `executable`. Original
# link targets are saved so the change is reversible.
#
# Idempotent. Run as the 'osint' user. No network needed.
set -uo pipefail

BASE="${OSINT_BASE:-/home/osint/Eszkozok}"
BACKUP="/home/osint/.venv-symlink-backup.tsv"
MODE="${MODE:-apply}"   # apply | verify

log(){ printf '%s\n' "$*"; }

count_pkgs(){ # venvdir -> number of entries visible on sys.path site-packages
  "$1/bin/python3" -c 'import sys,os
d=[x for x in sys.path if "site-packages" in x]
print(sum(len(os.listdir(x)) for x in d if os.path.isdir(x)))' 2>/dev/null || echo 0
}

log "=== venv interpreter repair ==="
log ""
printf '%-16s %-9s %-9s %-7s %-7s %s\n' TOOL CFG_VER LIBDIR BEFORE AFTER ACTION
printf -- '---------------------------------------------------------------------------\n'

shopt -s nullglob
fixed=0; okalready=0; failed=0

for venv in "$BASE"/*/*venv*/ "$BASE"/*/venv/; do
    venv="${venv%/}"
    [ -d "$venv" ] || continue
    [ -f "$venv/pyvenv.cfg" ] || continue
    tool="$(basename "$(dirname "$venv")")"

    # what the venv was built with, per its own config
    exe="$(sed -n 's/^executable[[:space:]]*=[[:space:]]*//p' "$venv/pyvenv.cfg" | head -1)"
    cfgver="$(sed -n 's/^version[[:space:]]*=[[:space:]]*//p' "$venv/pyvenv.cfg" | head -1)"
    libdir="$(ls -d "$venv"/lib/python3.* 2>/dev/null | head -1)"
    libver="$(basename "${libdir:-none}")"          # e.g. python3.13

    # prefer pyvenv.cfg's executable; fall back to matching the lib dir
    target=""
    if [ -n "$exe" ] && [ -x "$exe" ]; then
        target="$exe"
    elif [ -x "/usr/bin/$libver" ]; then
        target="/usr/bin/$libver"
    fi

    before="$(count_pkgs "$venv")"

    # A venv that works today but symlinks the UNVERSIONED /usr/bin/python3 is
    # a time bomb: the next python minor bump silently empties it. Pin those to
    # the absolute versioned interpreter they currently resolve to.
    if [ "$before" -gt 0 ]; then
        cur_link="$(readlink "$venv/bin/python3" 2>/dev/null || true)"
        if [ "$cur_link" = "/usr/bin/python3" ] || [ "$cur_link" = "python3" ]; then
            runver="$("$venv/bin/python3" -c 'import sys;print("python%d.%d"%sys.version_info[:2])' 2>/dev/null)"
            if [ -n "$runver" ] && [ -x "/usr/bin/$runver" ]; then
                for link in python python3 "$runver"; do
                    p="$venv/bin/$link"
                    [ -L "$p" ] || continue
                    grep -qF "$p	" "$BACKUP" 2>/dev/null || printf '%s\t%s\n' "$p" "$(readlink "$p")" >> "$BACKUP"
                done
                ln -sfn "/usr/bin/$runver" "$venv/bin/python3"
                ln -sfn python3 "$venv/bin/python"
                ln -sfn python3 "$venv/bin/$runver"
                after="$(count_pkgs "$venv")"
                if [ "$after" -gt 0 ]; then
                    printf '%-16s %-9s %-9s %-7s %-7s %s\n' "$tool" "$cfgver" "$libver" "$before" "$after" "PINNED -> /usr/bin/$runver"
                    fixed=$((fixed+1))
                else
                    # never leave it worse than we found it
                    ln -sfn /usr/bin/python3 "$venv/bin/python3"
                    printf '%-16s %-9s %-9s %-7s %-7s %s\n' "$tool" "$cfgver" "$libver" "$before" "$after" "pin reverted (would have broken)"
                    failed=$((failed+1))
                fi
                continue
            fi
        fi
        printf '%-16s %-9s %-9s %-7s %-7s %s\n' "$tool" "$cfgver" "$libver" "$before" "$before" "already pinned"
        okalready=$((okalready+1))
        continue
    fi

    if [ -z "$target" ]; then
        printf '%-16s %-9s %-9s %-7s %-7s %s\n' "$tool" "$cfgver" "$libver" "$before" "-" "NO INTERPRETER ($libver missing)"
        failed=$((failed+1))
        continue
    fi

    if [ "$MODE" = verify ]; then
        printf '%-16s %-9s %-9s %-7s %-7s %s\n' "$tool" "$cfgver" "$libver" "$before" "?" "would repoint -> $target"
        continue
    fi

    # record the old targets once, so this is reversible
    for link in python python3 "$libver"; do
        p="$venv/bin/$link"
        [ -L "$p" ] || continue
        grep -qF "$p	" "$BACKUP" 2>/dev/null || printf '%s\t%s\n' "$p" "$(readlink "$p")" >> "$BACKUP"
    done

    # absolute versioned interpreter, with python/python3.X chaining to it
    ln -sfn "$target"  "$venv/bin/python3"
    ln -sfn python3    "$venv/bin/python"
    ln -sfn python3    "$venv/bin/$libver"

    after="$(count_pkgs "$venv")"
    if [ "$after" -gt 0 ]; then
        printf '%-16s %-9s %-9s %-7s %-7s %s\n' "$tool" "$cfgver" "$libver" "$before" "$after" "REPOINTED -> $target"
        fixed=$((fixed+1))
    else
        printf '%-16s %-9s %-9s %-7s %-7s %s\n' "$tool" "$cfgver" "$libver" "$before" "$after" "STILL BROKEN"
        failed=$((failed+1))
    fi
done

log ""
log "repointed=$fixed  already-ok=$okalready  failed=$failed"
[ -f "$BACKUP" ] && log "old symlink targets recorded in $BACKUP"
log ""

# ---------------------------------------------------------------- guard ---
# python3.13 must stay installed or every repointed venv breaks again on the
# next autoremove. python3.13-venv is already manual, which holds python3.13,
# but mark the interpreter itself explicitly too.
log "=== keeping python3.13 safe from autoremove ==="
for p in python3.13 python3.13-venv; do
    if dpkg -s "$p" >/dev/null 2>&1; then
        echo "${SUDOPW:-osint}" | sudo -S -p '' apt-mark manual "$p" 2>&1 | sed 's/^/  /'
    else
        log "  $p: not installed"
    fi
done
log ""

log "=== pip presence per venv ==="
for venv in "$BASE"/*/*venv*/; do
    venv="${venv%/}"
    [ -f "$venv/pyvenv.cfg" ] || continue
    tool="$(basename "$(dirname "$venv")")"
    if "$venv/bin/python3" -c 'import pip' 2>/dev/null; then
        printf '  %-16s pip ok\n' "$tool"
    else
        printf '  %-16s NO PIP\n' "$tool"
    fi
done
