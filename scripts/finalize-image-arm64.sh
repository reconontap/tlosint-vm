#!/bin/bash
# finalize-image-arm64.sh -- give every imported copy its own identity.
#
# Upstream's cleanup-in.sh only does apt housekeeping; nothing in the build
# resets the things that MUST differ per student VM. Without this:
#
#   * /etc/machine-id is written during the build and shipped populated, so
#     systemd never regenerates it and every student shares one machine-id.
#     That is not cosmetic: systemd-networkd/NetworkManager derive the DHCP
#     client identifier (DUID) from it, so two VMs on the same classroom
#     network can collide over leases.
#   * /var/lib/dbus/machine-id is a real file with the same baked value.
#   * /etc/ssh/ssh_host_* keys, once generated, would be identical everywhere.
#
# Mirrors what the amd64 student image does in finalize_student.sh.
set -eu

echo "=== per-clone identity reset ==="

# Emptied, NOT deleted: systemd regenerates a machine-id only when the file
# exists and is empty. Deleting it can leave a read-only /etc at first boot
# with nowhere to write.
: > /etc/machine-id
echo "  /etc/machine-id emptied ($(wc -c < /etc/machine-id) bytes)"

rm -f /var/lib/dbus/machine-id
ln -sf /etc/machine-id /var/lib/dbus/machine-id
echo "  /var/lib/dbus/machine-id -> symlink to /etc/machine-id"

rm -f /etc/ssh/ssh_host_*
echo "  ssh host keys removed (regenerate-ssh-host-keys recreates them at first boot)"

rm -f /etc/udev/rules.d/70-persistent-net.rules 2>/dev/null || true

echo "=== logs and shell history ==="
find /var/log -type f \( -name '*.log' -o -name '*.gz' -o -name '*.1' \) -delete 2>/dev/null || true
: > /var/log/wtmp 2>/dev/null || true
: > /var/log/btmp 2>/dev/null || true
rm -rf /var/log/journal/* 2>/dev/null || true
for h in /root /home/*; do
    rm -f "$h/.bash_history" "$h/.zsh_history" "$h/.python_history" 2>/dev/null || true
done
echo "  cleared"

echo "=== sanity ==="
echo "  hostname:   $(cat /etc/hostname)"
echo "  machine-id: $(wc -c < /etc/machine-id) bytes (0 = regenerates at boot)"
echo "  host keys:  $(ls -1 /etc/ssh/ssh_host_* 2>/dev/null | wc -l) (0 expected)"

# A build that bakes the builder's hostname into the image is a bug; catch it
# here rather than letting students see it on the lightdm greeter.
if grep -qiE 'runner|fv-az|^$' /etc/hostname; then
    echo "ERROR: /etc/hostname looks like a build-machine name: $(cat /etc/hostname)" >&2
    exit 1
fi

echo "FINALIZE-IMAGE-DONE"
