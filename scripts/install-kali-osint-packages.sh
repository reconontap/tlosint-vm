#!/bin/bash
# OSINT tooling that comes from the Kali archive itself.
#
# Every package here was verified present in kali-rolling binary-arm64
# (main/contrib/non-free) before being listed -- see the arm64 audit. Anything
# that only exists as amd64 is handled elsewhere:
#   grub-pc / linux-image-amd64  -> arm64 equivalents in the recipe
#   virtualbox-guest-x11         -> qemu-guest-agent + spice-vdagent
#   mullvad-browser              -> upstream tarball (install-appimages.sh)
set -eu

export DEBIAN_FRONTEND=noninteractive

apt-get update

# Kali base + Xfce desktop metapackages
apt-get install -y --no-install-recommends \
    kali-linux-core \
    kali-desktop-xfce \
    kali-defaults \
    kali-themes

# ---------------------------------------------------------------------------
# OSINT tools referenced by the course slides (modules 03-08).
#
# apt-get install is ATOMIC: one unavailable name aborts the whole transaction,
# so a single amd64-only package would silently leave every other tool
# uninstalled -- and the trailing `|| echo WARN` would hide it. install_pkgs()
# therefore retries package-by-package so one bad name costs only that package,
# and reports exactly what failed.
#
# torbrowser-launcher is deliberately absent: it has no arm64 build in
# kali-rolling (verified against the package index 2026-12-02), and the Tor
# Project publishes no arm64 Linux Tor Browser. The `tor` daemon IS available
# and is installed; Mullvad Browser (install-appimages.sh) covers the
# private-browsing material in module 03.
# ---------------------------------------------------------------------------
install_pkgs() {
    if apt-get install -y \
        -o Dpkg::Options::="--force-confdef" \
        -o Dpkg::Options::="--force-confold" "$@"; then
        echo "INFO: all ${#} packages installed"
        return 0
    fi
    echo "WARN: bulk install failed - retrying individually so one bad name does not sink the rest"
    local failed=()
    for p in "$@"; do
        apt-get install -y \
            -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold" "$p" >/dev/null 2>&1 \
            || failed+=("$p")
    done
    if [ "${#failed[@]}" -gt 0 ]; then
        echo "WARN: these packages could not be installed on $(dpkg --print-architecture): ${failed[*]}"
    else
        echo "INFO: all packages installed on retry"
    fi
}

install_pkgs \
    metagoofil \
    recon-ng \
    maltego \
    theharvester \
    spiderfoot \
    photon \
    sublist3r \
    amass \
    gobuster \
    ffuf \
    subfinder \
    eyewitness \
    steghide \
    libimage-exiftool-perl \
    whatweb \
    dnsrecon \
    dmitry \
    wafw00f \
    nmap \
    whois \
    stegseek \
    sherlock \
    finalrecon \
    wordlists \
    tor \
    firefox-esr \
    chromium \
    keepassxc \
    gedit \
    jq parallel git curl wget zsh \
    python3-pip python3-venv pipx golang-go
# (install_pkgs reports its own failures; no trailing `|| echo` needed -- that
# used to swallow the result of the whole transaction)

# stegseek (module 07 p18) is demonstrated with a wordlist; rockyou ships gzipped
if [ -f /usr/share/wordlists/rockyou.txt.gz ] && [ ! -f /usr/share/wordlists/rockyou.txt ]; then
    gunzip -k /usr/share/wordlists/rockyou.txt.gz \
        && echo "INFO: rockyou.txt unpacked for stegseek/gobuster/ffuf"
fi

apt-get clean
rm -rf /var/lib/apt/lists/*

echo "INFO: Kali OSINT packages installed"
