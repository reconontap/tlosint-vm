#!/bin/sh
# arm64 has no BIOS path: GRUB must be installed as an EFI binary onto the ESP.
# --removable writes /EFI/BOOT/BOOTAA64.EFI, which UTM's EFI firmware will boot
# without needing an NVRAM boot entry (NVRAM is not persisted in a fresh VM).
set -eu

export DEBIAN_FRONTEND=noninteractive

echo "INFO: installing GRUB for arm64-efi"
grub-install \
    --target=arm64-efi \
    --efi-directory=/boot/efi \
    --bootloader-id=kali \
    --removable \
    --no-nvram

# Quiet, predictable boot; serial console helps when debugging headless builds.
if [ -f /etc/default/grub ]; then
    sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=3/' /etc/default/grub
    sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT="quiet"/' /etc/default/grub
fi

update-grub

# Sanity check: the removable path must exist or the VM will not boot at all.
if [ ! -f /boot/efi/EFI/BOOT/BOOTAA64.EFI ]; then
    echo "ERROR: /boot/efi/EFI/BOOT/BOOTAA64.EFI was not created" >&2
    exit 1
fi
echo "INFO: BOOTAA64.EFI present"
