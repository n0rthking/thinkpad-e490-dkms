#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
[[ $EUID == 0 ]] || { echo 'Run with sudo.' >&2; exit 1; }
src=/usr/src/thinkpad-e490-2.1
[[ -f $src/dkms.conf ]] || { echo 'No thinkpad-e490 2.1 source directory.' >&2; exit 1; }
kernels=()
for f in /lib/modules/*/extra/thinkpad_acpi.ko*; do
    [[ -f $f ]] || continue
    [[ $(modinfo -F e490_patch "$f") == 2.1 ]] || continue
    k=${f#/lib/modules/}
    kernels+=("${k%%/*}")
done
if [[ -d /var/lib/dkms/thinkpad-e490/2.1 ]]; then
    dkms remove thinkpad-e490/2.1 --all
fi
backup=$(mktemp -d /var/lib/thinkpad-e490-removed.XXXXXXXX)
mv "$src" "$backup/"
echo "Source backup in $backup"
for k in "${kernels[@]}"; do
    [[ -e /boot/vmlinuz-$k ]] || continue
    depmod -a "$k"
    for m in thinkpad_acpi typec_ucsi ucsi_acpi; do
        f=$(modinfo -k "$k" -n "$m")
        [[ $f == */kernel/drivers/* ]] || { echo "Check $f before rebooting" >&2; exit 1; }
    done
    dracut --force --kver "$k"
done
echo 'Removal complete. Reboot to activate stock drivers.'
