#!/bin/sh
# Create the image's swap file. arm64-specific replacement for upstream's
# scripts/create-swapfile.sh, which cannot work in this build environment.
#
# WHY UPSTREAM'S VERSION FAILS HERE
#   mkswap: error: /swapfile is mounted; will not make swapspace
#
# Nothing inside the image is mounted. GitHub's hosted arm64 runners expose no
# /dev/kvm (actions/runner-images#14062), so debos runs with
# --disable-fakemachine -- there is no private mount namespace, and /proc is
# the runner's. The runner has its own ACTIVE /swapfile, so libmount matches
# our target by path string in /proc/swaps and mkswap refuses. `mkswap -f`
# does not override that specific check; it only forces past size/partition
# objections.
#
# Formatting under a name the runner does not have, then renaming into place,
# avoids the string collision and yields a byte-identical swap file.
set -eu

TMP=/swapfile.mkswap
FINAL=/swapfile

rm -f "$TMP"
i=1
while [ "$i" -le 5 ]; do
    if fallocate -v -l 1G "$TMP"; then
        break
    fi
    rm -f "$TMP"
    if [ "$i" -lt 5 ]; then
        echo "Retrying in 5 seconds..."
        sleep 5
    else
        echo "Aborting: could not allocate $TMP" >&2
        exit 1
    fi
    i=$((i + 1))
done

chmod 600 "$TMP"
mkswap -f "$TMP"
mv -f "$TMP" "$FINAL"

# Assert it really is swap space, so a silent failure cannot ship an image
# whose fstab references a file systemd will fail to activate at boot.
if ! file -b "$FINAL" 2>/dev/null | grep -qi swap; then
    # `file` may be absent in the chroot; fall back to the magic string.
    if ! tail -c 4096 "$FINAL" | grep -qa SWAPSPACE2; then
        echo "ERROR: $FINAL does not look like swap space" >&2
        exit 1
    fi
fi

echo "$FINAL none swap defaults 0 0" >> /etc/fstab
ls -l "$FINAL"
echo "INFO: swap file created and registered in /etc/fstab"
