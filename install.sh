#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Fedora only. No package installation, live module swaps or boot argument edits.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
cd "$(dirname "$0")"
fail() { echo "$*" >&2; exit 1; }
check=0
if [[ ${1:-} == --check ]]; then check=1; shift; fi
((check || EUID == 0)) || fail 'Run with sudo after reviewing the sources.'
[[ $# -le 1 ]] || fail 'Usage: sudo ./install.sh [--check] [kernel-release]'
k=${1:-$(uname -r)}
[[ $k =~ ^[0-9][a-zA-Z0-9._+-]*\.x86_64$ ]] || fail 'Expected an x86_64 kernel release.'
[[ $(cat /sys/class/dmi/id/sys_vendor) == LENOVO &&
   $(cat /sys/class/dmi/id/product_version) == 'ThinkPad E490' &&
   $(cat /sys/class/dmi/id/bios_version) == 'R0YET54P (1.37 )' ]] ||
   fail 'Machine or BIOS differs from the tested configuration.'
pkg=thinkpad-e490-2.0
src=/usr/src/$pkg
[[ ! -e $src && ! -L $src && ! -e /var/lib/dkms/thinkpad-e490/2.0 ]] ||
    fail 'Already present. Check dkms status and use verify.sh.'
[[ -x /usr/lib/kernel/install.d/40-dkms.install ]] || fail 'Install Fedora DKMS first.'
[[ -f /lib/modules/$k/build/Makefile && -f /boot/vmlinuz-$k ]] ||
    fail "Missing kernel or kernel-devel for $k"
previous=stock
active=/var/lib/dkms/thinkpad-e490/kernel-$k-x86_64
if [[ -L $active ]]; then
    [[ $(readlink "$active") == "1.0/$k/x86_64" && -d $active/module ]] ||
        fail 'Unexpected DKMS version or missing backup build.'
    previous=1.0
fi
for m in thinkpad_acpi typec_ucsi ucsi_acpi; do
    f=$(modinfo -k "$k" -n "$m")
    if [[ $previous == 1.0 ]]; then
        [[ $f == */extra/* && $(modinfo -F e490_patch "$f") == 1.0 ]] ||
            fail "Unexpected existing driver $f"
        cmp -s "$f" "$active/module/${f##*/}" || fail "DKMS backup differs for $m"
    else
        [[ $f == */kernel/drivers/* ]] || fail "Unexpected existing driver $f"
    fi
done
sha256sum --quiet -c SHA256SUMS
[[ -z $(find "$pkg" ! -type d ! -type f -print -quit) ]] || fail 'Unexpected file type.'
echo "Preflight passed for $k ($previous -> 2.0)"
((check == 0)) || exit 0
mkdir -m 755 "$src"
trap 'echo "Install incomplete. Review dkms status and the rollback instructions." >&2' ERR
while read -r hash file; do
    [[ $file == "$pkg/"* && $file != *..* ]] || fail 'Unexpected source path.'
    install -D -m 644 "$file" "/usr/src/$file"
done <SHA256SUMS
(cd /usr/src && sha256sum --quiet -c -) < SHA256SUMS
restorecon -R "$src"
dkms add -m thinkpad-e490 -v 2.0
dkms build -m thinkpad-e490 -v 2.0 -k "$k"
# Fedora DKMS switches the active version for this kernel during install.
# Keep the old build registered for rollback and leave other kernels alone.
dkms install -m thinkpad-e490 -v 2.0 -k "$k"
depmod -a "$k"
for m in thinkpad_acpi typec_ucsi ucsi_acpi; do
    [[ $(modinfo -k "$k" -F e490_patch "$m") == 2.0 ]] || fail "$m not selected"
done
dracut --force --kver "$k"
dkms status -m thinkpad-e490
echo "Installed on disk for $k. Reboot into that kernel and run ./verify.sh."
