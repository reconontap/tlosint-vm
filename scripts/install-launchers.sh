#!/usr/bin/env bash
# install_launchers.sh -- make every course tool start from ONE typed command,
# and give the environment-dependent ones a double-clickable desktop icon.
#
# Runs as root (needs /usr/local/bin and apt). Idempotent: safe to re-run.
# Architecture-agnostic on purpose -- the same script serves the amd64
# student/teacher VMs and the arm64 build.
#
# WHY WRAPPERS AND NOT ALIASES
#   An alias exists only inside an interactive shell that sourced the rc file.
#   It does not work from a .desktop launcher, from a script, from `xargs`, or
#   under `sudo`. A wrapper in /usr/local/bin works everywhere, so a single
#   mechanism serves both halves of the request.
#
# PATH ORDER ON THIS IMAGE
#   ~/.cargo/bin : ~/.local/bin : /usr/local/sbin : /usr/sbin : /sbin :
#   /usr/local/bin : /usr/bin : /bin
#   /usr/local/bin precedes /usr/bin, so a wrapper WOULD shadow a Kali binary
#   of the same name. install_wrapper() therefore refuses to take a name that
#   already resolves outside /usr/local/bin -- metagoofil, sherlock,
#   finalrecon and theHarvester are Kali packages and must stay untouched.
#   ~/.local/bin precedes it too, so the pipx tools (maigret, ghunt, bbot)
#   keep winning.
#
# WHY EVERY Exec= POINTS AT A SCRIPT
#   The Desktop Entry spec tokenises Exec= itself and treats ; | $ as
#   reserved. An inline shell pipeline there is silently mangled, so each
#   launcher is a real file in ~/Eszkozok/launchers and Exec= is just its path.
set -uo pipefail

USERNAME="${1:-osint}"
H="/home/$USERNAME"
B="$H/Eszkozok"
L="$B/launchers"
BIN=/usr/local/bin
SHARE=/usr/local/share/osint-tools
APPS="$H/.local/share/applications"
DESK="$(runuser -u "$USERNAME" -- xdg-user-dir DESKTOP 2>/dev/null || true)"
[ -n "$DESK" ] && [ -d "$DESK" ] || DESK="$H/Desktop"
export DEBIAN_FRONTEND=noninteractive

MADE_WRAPPER=0; SKIPPED_WRAPPER=0; MADE_DESKTOP=0; MADE_LINK=0; MADE_MENU=0
# Must be assigned, not merely declared: `declare -a NOTES` leaves it unset,
# and ${#NOTES[@]} on an unset array trips `set -u`.
NOTES=()

say(){ printf '%s\n' "$*"; }
note(){ NOTES+=("$*"); say "    NOTE: $*"; }

# ---------------------------------------------------------------------------
# Single source of truth. Wrappers, launchers, menu entries and the cheat
# sheet are all generated from this table, so they cannot drift apart.
#
#   cmd | kind | dir | venv | entry | Pretty name | example invocation
#
# kinds:
#   venvpy  - python script in a venv that needs its own directory as cwd
#   venvbin - console script the venv already provides in its bin/
#   gobin   - binary in ~/go/bin, which is NOT on PATH
#   appimg  - AppImage / GUI app in the home directory
#   syscmd  - already a working command; cheat sheet + menu entry only
# ---------------------------------------------------------------------------
read -r -d '' TOOLS <<'TABLE'
blackbird|venvpy|blackbird|blackbird-venv|blackbird.py|blackbird|blackbird -u johndoe
crosslinked|venvpy|crosslinked|crosslinked-venv|crosslinked.py|crosslinked|crosslinked -f '{f}.{l}@example.com' example
ctfr|venvpy|ctfr|ctfr-venv|ctfr.py|ctfr|ctfr -d example.com
dialback|venvpy|DialBack|DialBack-venv|dialback.py|DialBack|dialback --country HU +36301234567
infoga|venvpy|Infoga|Infoga-venv|infoga.py|Infoga|infoga --domain example.com --source all -v 2
metagoofil-fork|venvpy|metagoofil|metagoofil-venv|metagoofil.py|metagoofil (fork)|metagoofil-fork -d example.com -t pdf
zehef|venvpy|Zehef|zehef-venv|zehef.py|Zehef|zehef someone@example.com
holehe|venvbin|holehe|holehe-venv|holehe|holehe|holehe someone@example.com
xeuledoc|venvbin|xeuledoc|xeuledoc-venv|xeuledoc|xeuledoc|xeuledoc <google-doc-url>
assetfinder|gobin|||assetfinder|assetfinder|assetfinder --subs-only example.com
gau|gobin|||gau|gau|gau example.com
github-subdomains|gobin|||github-subdomains|github-subdomains|github-subdomains -d example.com -t <token>
hakrawler|gobin|||hakrawler|hakrawler|echo https://example.com \| hakrawler
katana|gobin|||katana|katana|katana -u https://example.com
waybackurls|gobin|||waybackurls|waybackurls|waybackurls example.com
joplin|appimg|||Joplin-3.5.12.AppImage|Joplin|joplin
obsidian|appimg|||Obsidian.AppImage|Obsidian|obsidian
spiderfoot|syscmd||||SpiderFoot|spiderfoot -l 127.0.0.1:5001
theHarvester|syscmd||||theHarvester|theHarvester -d example.com -b all
metagoofil|syscmd||||metagoofil (Kali)|metagoofil -d example.com -t pdf
maigret|syscmd||||maigret|maigret johndoe
ghunt|syscmd||||GHunt|ghunt email someone@gmail.com
bbot|syscmd||||bbot|bbot -t example.com -p subdomain-enum
sherlock|syscmd||||sherlock|sherlock johndoe
finalrecon|syscmd||||FinalRecon|finalrecon --full https://example.com
recon-ng|syscmd||||recon-ng|recon-ng
amass|syscmd||||amass|amass enum -d example.com
subfinder|syscmd||||subfinder|subfinder -d example.com
sublist3r|syscmd||||Sublist3r|sublist3r -d example.com
findomain|syscmd||||findomain|findomain -t example.com
gobuster|syscmd||||gobuster|gobuster dir -u https://example.com -w /usr/share/wordlists/dirb/common.txt
ffuf|syscmd||||ffuf|ffuf -u https://example.com/FUZZ -w /usr/share/wordlists/dirb/common.txt
eyewitness|syscmd||||EyeWitness|eyewitness --web -f urls.txt
nmap|syscmd||||nmap|nmap -sV example.com
whois|syscmd||||whois|whois example.com
exiftool|syscmd||||exiftool|exiftool kep.jpg
steghide|syscmd||||steghide|steghide extract -sf kep.jpg
stegseek|syscmd||||stegseek|stegseek kep.jpg /usr/share/wordlists/rockyou.txt
mullvad-browser|syscmd||||Mullvad Browser|mullvad-browser
firefox|syscmd||||Firefox|firefox
TABLE

# Desktop ICONS go to the tools where the icon earns its place: those that
# need an environment prepared for them. Every tool still gets an
# Applications-menu entry, so nothing is unreachable by pointing and clicking.
DESKTOP_ICON_FOR=" blackbird crosslinked ctfr dialback infoga metagoofil-fork zehef holehe xeuledoc spiderfoot theHarvester "

field(){ printf '%s' "$2" | cut -d'|' -f"$1"; }
unesc(){ printf '%s' "$1" | sed 's/\\|/|/g'; }

# find_cmd <name> -- where a command really lives, FROM THE STUDENT'S POINT OF
# VIEW. `command -v` is useless here: this script runs under sudo, whose
# secure_path has no ~/.local/bin, so the pipx tools (maigret, ghunt, bbot)
# looked absent on the first run. Probing explicit locations is both
# shell-independent and immune to the sudo PATH reset.
find_cmd(){
    local n="$1" p
    for p in "$BIN/$n" "$H/.local/bin/$n" "$H/go/bin/$n" \
             /usr/bin/"$n" /bin/"$n" /usr/sbin/"$n" /usr/local/sbin/"$n"; do
        [ -x "$p" ] && { printf '%s' "$p"; return 0; }
    done
    p="$(command -v "$n" 2>/dev/null || true)"
    [ -n "$p" ] && { printf '%s' "$p"; return 0; }
    return 1
}

# ---------------------------------------------------------------------------
say "=== 1. spiderfoot: replace the unrunnable clone with the Kali package ==="
# ~/Eszkozok/spiderfoot cannot run: sf.py imports cherrypy and its
# requirements.txt was never installed. Its pins (cryptography<4, lxml<5,
# networkx<2.7) have no cp313/cp314 wheels, so installing them would mean a
# compiler run likely to fail. Kali ships spiderfoot 4.0 as Architecture:all
# with maintained Debian deps -- byte-identical choice on arm64.
if find_cmd spiderfoot >/dev/null; then
    say "    already installed: $(find_cmd spiderfoot)"
else
    apt-get install -y --no-install-recommends spiderfoot 2>&1 | tail -3
    if ! find_cmd spiderfoot >/dev/null; then
        # The shipped apt index is weeks old, so a dependency version it names
        # can already be gone from the mirror (python3-pypdf 404'd). Refresh
        # the index and retry once before giving up.
        say "    first attempt failed; refreshing apt index and retrying"
        apt-get update 2>&1 | tail -2
        apt-get install -y --no-install-recommends spiderfoot 2>&1 | tail -3
    fi
    if find_cmd spiderfoot >/dev/null; then
        say "    installed: $(find_cmd spiderfoot)"
    else
        note "spiderfoot package install failed -- the command will be absent"
    fi
    apt-get clean
fi
if [ -d "$B/spiderfoot" ]; then
    # Rewritten unconditionally: an earlier version of this note claimed the
    # clone "cannot be run" because cherrypy is missing. Installing the Kali
    # package pulls python3-cherrypy and the rest in SYSTEM-WIDE, which
    # incidentally satisfies the clone's imports too -- `python3 sf.py --help`
    # works afterwards. The recommendation stands, the stated reason did not.
    cat > "$B/spiderfoot/OLVASD-EL.txt" <<'EOF'
Ebben a konyvtarban a SpiderFoot git klonja van. A tananyag erre a
konyvtarra hivatkozik, ezert maradt itt.

A kurzuson a TELEPITETT Kali csomagot hasznaljuk -- egyszeruen ird be:

    spiderfoot -l 127.0.0.1:5001

majd nyisd meg a bongeszoben: http://127.0.0.1:5001

Vagy kattints az asztalon az "OSINT: SpiderFoot" ikonra, az elinditja a
szervert es megnyitja a bongeszot.

Miert a csomagot es nem ezt a klont?
A klon requirements.txt-je regi, fix verziokat ir elo (cryptography<4,
lxml<5, networkx<2.7), amelyekhez a Python 3.13/3.14 alatt nincs keszre
forditott csomag. A klonnak nincs sajat venv-je sem. A Kali csomag
viszont a disztribucio altal karbantartott fuggosegekkel fut, es
ugyanaz a 4.0-os verzio.

Megjegyzes: a Kali csomag telepitese a cherrypy-t es a tobbi fuggoseget
rendszerszinten is felvitte, ezert a "python3 sf.py" ebben a
konyvtarban mar szinten elindul. Tamogatott ut tovabbra is a fenti
"spiderfoot" parancs.
EOF
    chown "$USERNAME:$USERNAME" "$B/spiderfoot/OLVASD-EL.txt"
    say "    clone kept for reference, with a note pointing at the packaged command"
fi

# ---------------------------------------------------------------------------
say ""
say "=== 2. ~/go/bin: PATH entry + symlinks ==="
# Six tools the course demonstrates live here and nothing put this directory
# on PATH, so gau / katana / waybackurls / assetfinder / hakrawler /
# github-subdomains were all command-not-found for students.
# Both fixes: the PATH entry (covers anything added later by `go install`) and
# symlinks (work from .desktop files and non-login shells, where rc files are
# never read).
for rc in "$H/.zshrc" "$H/.bashrc"; do
    [ -f "$rc" ] || continue
    if grep -q 'OSINT-COURSE go/bin' "$rc"; then
        say "    $(basename "$rc"): PATH entry already present"
    else
        cat >> "$rc" <<'EOF'

# --- OSINT-COURSE go/bin ---------------------------------------------------
# The course's Go tools (gau, katana, waybackurls, assetfinder, hakrawler,
# github-subdomains) install here. Without this they are not on PATH.
case ":$PATH:" in
  *":$HOME/go/bin:"*) ;;
  *) export PATH="$PATH:$HOME/go/bin" ;;
esac
EOF
        chown "$USERNAME:$USERNAME" "$rc"
        say "    $(basename "$rc"): PATH entry added"
    fi
done

# ---------------------------------------------------------------------------
# install_wrapper <name> <tmpfile>  -- never shadows a system-provided name.
install_wrapper(){
    local name="$1" body="$2" existing
    existing="$(find_cmd "$name" || true)"
    if [ -n "$existing" ] && [ "${existing#$BIN/}" = "$existing" ]; then
        say "    SKIP $name -- already provided by $existing (not shadowing)"
        SKIPPED_WRAPPER=$((SKIPPED_WRAPPER+1)); rm -f "$body"; return 1
    fi
    install -m 0755 "$body" "$BIN/$name"; rm -f "$body"
    MADE_WRAPPER=$((MADE_WRAPPER+1)); return 0
}

say ""
say "=== 3. one-word commands in $BIN ==="
# Explicit modes, NOT bare mkdir: sudo here runs with a restrictive umask, so
# `mkdir -p` produced a 0700 /usr/local/share/osint-tools and the cheat sheet
# inside it was unreadable for the student ("Permission denied") even though
# the file itself was 0644. The /usr/local/bin wrappers escaped this only
# because `install -m 0755` sets the mode explicitly.
install -d -m 0755 "$SHARE"
install -d -m 0755 -o "$USERNAME" -g "$USERNAME" "$L" "$APPS"

while IFS= read -r line; do
    [ -n "$line" ] || continue
    cmd="$(field 1 "$line")"; kind="$(field 2 "$line")"
    dir="$(field 3 "$line")"; venv="$(field 4 "$line")"; entry="$(field 5 "$line")"
    tmp="/tmp/.wrap.$$"

    case "$kind" in
    venvpy)
        # cwd matters: several of these open data files relative to their own
        # directory. The wrapper therefore cds -- and because that alone would
        # break a relative path the student typed, any argument naming an
        # existing file is first resolved to an absolute path. Flags and
        # non-path arguments pass through untouched.
        [ -d "$B/$dir" ] || { note "$cmd: $B/$dir missing -- skipped"; continue; }
        cat > "$tmp" <<EOF
#!/usr/bin/env bash
# $cmd -- generated by install_launchers.sh; runs $dir/$entry inside $venv.
TOOLDIR="$B/$dir"
PY="\$TOOLDIR/$venv/bin/python"
if [ ! -x "\$PY" ]; then
    echo "$cmd: venv interpreter missing: \$PY" >&2
    echo "probald: ~/Eszkozok/fix-venvs.sh" >&2
    exit 127
fi
args=()
for a in "\$@"; do
    if [ -e "\$a" ]; then args+=("\$(readlink -f -- "\$a")"); else args+=("\$a"); fi
done
cd "\$TOOLDIR" || exit 1
exec "\$PY" "\$TOOLDIR/$entry" \${args[@]+"\${args[@]}"}
EOF
        install_wrapper "$cmd" "$tmp" && say "    $cmd -> $dir/$entry ($venv)"
        ;;
    venvbin)
        [ -d "$B/$dir" ] || { note "$cmd: $B/$dir missing -- skipped"; continue; }
        cat > "$tmp" <<EOF
#!/usr/bin/env bash
# $cmd -- generated by install_launchers.sh; console script from $venv.
EXE="$B/$dir/$venv/bin/$entry"
if [ ! -x "\$EXE" ]; then
    echo "$cmd: missing \$EXE" >&2
    echo "probald: ~/Eszkozok/fix-venvs.sh" >&2
    exit 127
fi
exec "\$EXE" "\$@"
EOF
        install_wrapper "$cmd" "$tmp" && say "    $cmd -> $dir/$venv/bin/$entry"
        ;;
    gobin)
        target="$H/go/bin/$entry"
        [ -x "$target" ] || { note "$cmd: $target missing -- skipped"; continue; }
        existing="$(find_cmd "$cmd" || true)"
        # "$existing" != "$target" matters: find_cmd probes ~/go/bin itself, so
        # without this the tool we are trying to expose counts as its own
        # conflicting provider and the symlink is skipped -- which is exactly
        # what happened on the teacher VM, leaving the Go tools reachable only
        # from interactive shells that read .zshrc.
        if [ -n "$existing" ] && [ "${existing#$BIN/}" = "$existing" ] \
           && [ "$existing" != "$target" ]; then
            say "    SKIP $cmd -- already at $existing"; continue
        fi
        ln -sfn "$target" "$BIN/$cmd"
        MADE_LINK=$((MADE_LINK+1)); say "    $cmd -> $target (symlink)"
        ;;
    appimg)
        # The GUI apps are packaged differently per architecture: on amd64
        # they are AppImages in the home directory, while the arm64 build
        # installs Obsidian from a .deb and Joplin as an extracted AppImage.
        # So look in every plausible place rather than assuming one layout,
        # and if the distro already provides the command, leave it alone.
        target=""
        for cand in "$H/$entry" /opt/apps/"$cmd"/AppRun /opt/"$cmd"/AppRun \
                    "$H/$cmd/squashfs-root/AppRun" "$H/Applications/$entry" \
                    /opt/"$cmd"/"$cmd"; do
            [ -e "$cand" ] && { target="$cand"; break; }
        done
        if [ -z "$target" ]; then
            for cand in "$H"/*"${cmd:0:5}"*.AppImage "$H"/*"${cmd^}"*.AppImage; do
                [ -e "$cand" ] && { target="$cand"; break; }
            done
        fi
        if [ -z "$target" ]; then
            if find_cmd "$cmd" >/dev/null; then
                say "    $cmd -- already provided by $(find_cmd "$cmd"), no wrapper needed"
            else
                note "$cmd: no AppImage or binary found -- skipped"
            fi
            continue
        fi
        cat > "$tmp" <<EOF
#!/usr/bin/env bash
# $cmd -- generated by install_launchers.sh. A GUI app, so it is detached from
# the terminal: closing the terminal must not take the window down with it.
APP="$target"
if [ ! -e "\$APP" ]; then echo "$cmd: \$APP missing" >&2; exit 127; fi
setsid "\$APP" "\$@" >/dev/null 2>&1 </dev/null &
exit 0
EOF
        install_wrapper "$cmd" "$tmp" && say "    $cmd -> $target (detached)"
        ;;
    syscmd)
        find_cmd "$cmd" >/dev/null || \
            note "$cmd: expected to be a working command but it is MISSING"
        ;;
    esac
done <<< "$TOOLS"

# ---------------------------------------------------------------------------
say ""
say "=== 4. launchers + desktop/menu entries ==="
# Terminal launchers open a prepared, interactive shell and print the one-word
# example. They deliberately do NOT auto-run the tool: every one of these
# needs arguments, and some (hakrawler) read stdin, so auto-running would
# either error or hang on a blinking cursor.
make_term_launcher(){ # cmd dir venv example
    local cmd="$1" dir="$2" venv="$3" example="$4"
    local rc="$L/$cmd.rc" sh="$L/$cmd.sh"
    {
        echo '[ -f "$HOME/.bashrc" ] && source "$HOME/.bashrc"'
        if [ -n "$venv" ] && [ -d "$B/$dir/$venv" ]; then
            echo "source \"$B/$dir/$venv/bin/activate\""
        fi
        [ -n "$dir" ] && echo "cd \"$B/$dir\""
        echo 'echo'
        if [ -n "$venv" ]; then
            echo "echo \"== $cmd  (venv '$venv' aktiv) ==\""
        else
            echo "echo \"== $cmd ==\""
        fi
        [ -n "$dir" ] && echo "echo \"Konyvtar: $B/$dir\""
        echo "echo \"Egy szobol is indul:  $example\""
        echo "echo \"Sugo:                 $cmd --help\""
        echo 'echo'
    } > "$rc"
    cat > "$sh" <<EOF
#!/usr/bin/env bash
# Launcher for $cmd -- interactive shell with the environment ready.
exec bash --rcfile "$rc" -i
EOF
    chmod 0755 "$sh"; chmod 0644 "$rc"; chown "$USERNAME:$USERNAME" "$sh" "$rc"
}

# The previous round shipped four icons named after the tool's own
# capitalisation (osint-DialBack.desktop, osint-Infoga.desktop). This round
# generates them from the command name, which is lower case, so both would sit
# on the desktop pointing at the same launcher. Drop the legacy spelling.
drop_case_duplicate(){ # dir cmd
    # NOTE: the assignments below must be separate statements. In
    # `local a="$1" b="$a/x"`, bash expands every word BEFORE any of the
    # assignments take effect, so $a there is whatever was in scope already --
    # which was a stale global from the generator loop, making `keep` a bogus
    # relative path that never matched and so deleting the very file just
    # written. Learned the hard way.
    local dir="$1"
    local cmd="$2"
    local keep="$dir/osint-$cmd.desktop"
    local f base
    for f in "$dir"/osint-*.desktop; do
        [ -f "$f" ] || continue
        [ "$f" = "$keep" ] && continue
        base="$(basename "$f" .desktop)"
        base="${base#osint-}"
        # same name ignoring case => a duplicate of what we just generated
        if [ "$(printf '%s' "$base" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$cmd" | tr 'A-Z' 'a-z')" ]; then
            rm -f "$f"
            say "    removed duplicate icon $(basename "$f") (superseded by osint-$cmd.desktop)"
        fi
    done
}

make_desktop(){ # file name comment exec terminal
    cat > "$1" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=$2
Comment=$3
Exec=$4
Terminal=$5
Icon=utilities-terminal
Categories=System;Security;
EOF
    chmod 0755 "$1"; chown "$USERNAME:$USERNAME" "$1"
}

while IFS= read -r line; do
    [ -n "$line" ] || continue
    cmd="$(field 1 "$line")"; kind="$(field 2 "$line")"
    dir="$(field 3 "$line")"; venv="$(field 4 "$line")"
    pretty="$(field 6 "$line")"; example="$(unesc "$(field 7 "$line")")"

    case "$kind" in
    venvpy|venvbin)
        [ -x "$BIN/$cmd" ] || continue
        make_term_launcher "$cmd" "$dir" "$venv" "$example"
        execline="$L/$cmd.sh"; term=true
        ;;
    gobin)
        [ -e "$BIN/$cmd" ] || continue
        make_term_launcher "$cmd" "" "" "$example"
        execline="$L/$cmd.sh"; term=true
        ;;
    syscmd)
        find_cmd "$cmd" >/dev/null || continue
        if [ "$cmd" = "spiderfoot" ]; then
            cat > "$L/spiderfoot.sh" <<'EOF'
#!/usr/bin/env bash
# SpiderFoot web UI: start the server, then point the browser at it.
echo
echo "== SpiderFoot =="
echo "Web felulet indul itt:  http://127.0.0.1:5001"
echo "Leallitas: Ctrl+C"
echo
( sleep 5; xdg-open http://127.0.0.1:5001 >/dev/null 2>&1 ) &
exec spiderfoot -l 127.0.0.1:5001
EOF
            chmod 0755 "$L/spiderfoot.sh"
            chown "$USERNAME:$USERNAME" "$L/spiderfoot.sh"
        else
            make_term_launcher "$cmd" "" "" "$example"
        fi
        execline="$L/$cmd.sh"; term=true
        ;;
    appimg)
        [ -x "$BIN/$cmd" ] || continue
        execline="$BIN/$cmd"; term=false
        ;;
    *) continue ;;
    esac

    make_desktop "$APPS/osint-$cmd.desktop" "OSINT: $pretty" \
        "$pretty -- egy szobol: $example" "$execline" "$term"
    MADE_MENU=$((MADE_MENU+1))
    case "$DESKTOP_ICON_FOR" in
    *" $cmd "*)
        make_desktop "$DESK/osint-$cmd.desktop" "OSINT: $pretty" \
            "$pretty -- egy szobol: $example" "$execline" "$term"
        drop_case_duplicate "$DESK" "$cmd"
        drop_case_duplicate "$APPS" "$cmd"
        MADE_DESKTOP=$((MADE_DESKTOP+1))
        ;;
    esac
done <<< "$TOOLS"

# ---------------------------------------------------------------------------
say ""
say "=== 5. the 'osint-tools' cheat sheet ==="
CHEAT="$SHARE/cheatsheet.txt"
{
    echo "OSINT kurzus -- minden eszkoz EGY szobol indul"
    echo "=============================================="
    echo
    echo "Az alabbi nevek kozvetlenul beirhatok a terminalba."
    echo "A venv-es eszkozoknel a wrapper aktivalja a kornyezetet helyetted."
    echo "Asztali ikon: a kornyezetet igenylo eszkozokhoz (dupla klikk)."
    echo "Alkalmazas menu: MINDEN eszkoz, 'OSINT:' eloteggel."
    echo
    printf '%-20s %s\n' "PARANCS" "PELDA"
    printf '%-20s %s\n' "--------------------" "-----------------------------------------"
    while IFS= read -r l; do
        [ -n "$l" ] || continue
        printf '%-20s %s\n' "$(field 1 "$l")" "$(unesc "$(field 7 "$l")")"
    done <<< "$TOOLS"
    echo
    echo "Ha egy python eszkoz 'ModuleNotFoundError'-t ad egy rendszerfrissites"
    echo "utan, futtasd:   ~/Eszkozok/fix-venvs.sh"
    echo
    echo "SpiderFoot web felulet:  spiderfoot -l 127.0.0.1:5001"
    echo "                         majd: http://127.0.0.1:5001"
} > "$CHEAT"
chmod 0644 "$CHEAT"
chmod 0755 "$SHARE"          # see the umask note above
# Prove it is actually readable by the student rather than assuming it.
if runuser -u "$USERNAME" -- test -r "$CHEAT"; then
    say "    cheat sheet readable by $USERNAME: yes"
else
    note "cheat sheet is NOT readable by $USERNAME -- check modes on $SHARE"
fi

cat > "$BIN/osint-tools" <<EOF
#!/usr/bin/env bash
# Prints the course tool cheat sheet.
CHEAT="$CHEAT"
if [ -t 1 ] && command -v less >/dev/null 2>&1; then exec less -FXR "\$CHEAT"; fi
exec cat "\$CHEAT"
EOF
chmod 0755 "$BIN/osint-tools"
say "    osint-tools -> $CHEAT ($(wc -l < "$CHEAT") lines)"

cat > "$L/osint-tools.sh" <<'EOF'
#!/usr/bin/env bash
# Show the cheat sheet, then leave a usable shell open.
exec bash --rcfile /dev/stdin -i <<'RC'
[ -f "$HOME/.bashrc" ] && source "$HOME/.bashrc"
cat /usr/local/share/osint-tools/cheatsheet.txt
RC
EOF
chmod 0755 "$L/osint-tools.sh"; chown "$USERNAME:$USERNAME" "$L/osint-tools.sh"
make_desktop "$DESK/osint-00-MINDEN-ESZKOZ.desktop" "OSINT: minden eszkoz (lista)" \
    "A kurzus osszes eszkoze es a hozza tartozo egyszavas parancs" \
    "$L/osint-tools.sh" true
make_desktop "$APPS/osint-00-tools.desktop" "OSINT: minden eszkoz (lista)" \
    "A kurzus osszes eszkoze" "$L/osint-tools.sh" true
MADE_DESKTOP=$((MADE_DESKTOP+1))

# ---------------------------------------------------------------------------
say ""
say "=== 6. make the desktop icons launch in two clicks ==="
# xfdesktop 4.20 will not run a .desktop file it does not trust; it shows a
# prompt instead. Trust = executable bit AND metadata::xfce-exe-checksum equal
# to the file's SHA-256. The checksum needs a session bus, so it is
# best-effort; the executable bit alone already removes the
# "not marked as executable" dialog.
chmod 0755 "$DESK"/*.desktop 2>/dev/null || true
chown "$USERNAME:$USERNAME" "$DESK"/*.desktop 2>/dev/null || true
gio_ok=0; gio_fail=0
if command -v gio >/dev/null 2>&1 && command -v dbus-run-session >/dev/null 2>&1; then
    for f in "$DESK"/*.desktop; do
        [ -f "$f" ] || continue
        sum="$(sha256sum "$f" | cut -d' ' -f1)"
        if runuser -u "$USERNAME" -- dbus-run-session -- \
             gio set -t string "$f" metadata::xfce-exe-checksum "$sum" 2>/dev/null
        then gio_ok=$((gio_ok+1)); else gio_fail=$((gio_fail+1)); fi
    done
else
    note "gio or dbus-run-session absent -- trust checksums not set"
fi
say "    executable bit set on $(ls -1 "$DESK"/*.desktop 2>/dev/null | wc -l) desktop files"
say "    xfce trust checksum: $gio_ok set, $gio_fail failed"
[ "$gio_fail" -gt 0 ] && note "$gio_fail icons may ask for confirmation on first launch"

update-desktop-database "$APPS" 2>/dev/null || true
chown -R "$USERNAME:$USERNAME" "$APPS" "$L"

say ""
say "=== SUMMARY ==="
say "  wrappers created:   $MADE_WRAPPER"
say "  wrappers skipped:   $SKIPPED_WRAPPER (name already provided by the system)"
say "  go symlinks:        $MADE_LINK"
say "  desktop icons:      $MADE_DESKTOP"
say "  menu entries:       $MADE_MENU"
if [ "${#NOTES[@]}" -gt 0 ]; then
    say "  notes:"
    for n in "${NOTES[@]}"; do say "    - $n"; done
fi
say ""
say "INSTALL-LAUNCHERS-DONE"
