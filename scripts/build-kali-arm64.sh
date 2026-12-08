#!/bin/bash
# Build the TLOSINT Kali ARM64 qcow2 for Apple Silicon / UTM.
# Runs inside the tlvm-kali-arm64-builder container on an ubuntu-24.04-arm runner.
#
# NOTE ON KVM: GitHub's hosted arm64 runners do not expose /dev/kvm
# (actions/runner-images#14062), so debos cannot use its fakemachine/KVM
# backend. We therefore run debos as root in a --privileged container with
# /dev bind-mounted, which is the same approach tracelabs/tlosint-vm uses for
# its Debian arm64 build. Native arm64 CPU means no emulation penalty.
set -eu

KEEP=false
ZIP=false
VERSION=${VERSION:-dev}
OUTDIR=images
LOCALE=${LOCALE:-en_US.UTF-8}
TIMEZONE=${TIMEZONE:-Europe/Budapest}
USERNAME=${USERNAME:-osint}
PASSWORD=${PASSWORD:-osint}
# NOT `HOSTNAME=${HOSTNAME:-tlosint}`: bash presets HOSTNAME to the machine's
# own name, so the default never applied and the BUILD RUNNER's hostname was
# baked into the image -- every student VM came up as (and showed, on the
# lightdm greeter) something like runnervm8zzg9. Use a name bash does not own.
VM_HOSTNAME=${VM_HOSTNAME:-tlosint}
SIZE=${SIZE:-60GB}
BRANCH=${BRANCH:-kali-rolling}
MIRROR=${MIRROR:-http://http.kali.org/kali}

while [ $# -gt 0 ]; do
    case $1 in
        --keep) KEEP=true ;;
        --zip)  ZIP=true ;;
        *) echo "ERROR: unknown option '$1'" >&2; exit 1 ;;
    esac
    shift
done

mkdir -p "$OUTDIR"
OUTPUT="$OUTDIR/tlosint-kali-arm64-${VERSION}"

# debos resolves `keyring-file` RELATIVE TO THE RECIPE DIRECTORY, so an
# absolute /usr/share/keyrings/... path in the recipe would be looked up as
# <recipedir>/usr/share/keyrings/... and not found. Stage the builder's copy
# into the recipe directory under the name the recipe expects.
KEYRING_SRC=/usr/share/keyrings/kali-archive-keyring.gpg
KEYRING_DST=kali-archive-keyring.gpg
if [ -f "$KEYRING_SRC" ]; then
    cp -f "$KEYRING_SRC" "$KEYRING_DST"
    echo "  keyring  : $KEYRING_DST ($(wc -c < "$KEYRING_DST") bytes)"
else
    echo "ERROR: $KEYRING_SRC missing -- the builder image did not install the Kali keyring" >&2
    exit 1
fi

echo "Building TLOSINT Kali ARM64: $OUTPUT.qcow2"
echo "  branch   : $BRANCH"
echo "  mirror   : $MIRROR"
echo "  size     : $SIZE"
echo "  user     : $USERNAME / $PASSWORD"
echo "  hostname : $VM_HOSTNAME"
echo "  timezone : $TIMEZONE"

debos \
    --disable-fakemachine \
    --memory=4G \
    --scratchsize=30G \
    -t arch:arm64 \
    -t branch:"$BRANCH" \
    -t mirror:"$MIRROR" \
    -t hostname:"$VM_HOSTNAME" \
    -t imagename:"$OUTPUT" \
    -t keep:"$KEEP" \
    -t locale:"$LOCALE" \
    -t password:"$PASSWORD" \
    -t size:"$SIZE" \
    -t timezone:"$TIMEZONE" \
    -t username:"$USERNAME" \
    -t zip:"$ZIP" \
    tlosint-kali-arm64.yaml

echo ""
echo "Build complete: ${OUTPUT}.qcow2"
ls -lh "${OUTPUT}".qcow2 2>/dev/null || true
echo "Import into UTM (Virtualize > Linux > existing disk image)."
