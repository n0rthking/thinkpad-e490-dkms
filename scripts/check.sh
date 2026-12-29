#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
sha256sum --quiet -c SHA256SUMS
for script in *.sh scripts/*.sh; do bash -n "$script"; done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pkg=thinkpad-e490-2.1
u=drivers/usb/typec/ucsi
t=drivers/platform/x86/lenovo
mkdir -p "$tmp/$u" "$tmp/$t"
cp "$pkg"/ucsi/*.[ch] "$tmp/$u/"
cp "$pkg"/lenovo/thinkpad_acpi.c "$tmp/$t/"
cp "$pkg/dual_accel_detect.h" "$tmp/drivers/platform/x86/"
for diff in patches/*.patch; do
    patch --quiet --batch --fuzz=0 -R -p1 -d "$tmp" < "$diff"
done
(cd "$tmp" && sha256sum --quiet -c -) < scripts/base.sha256
for diff in patches/*.patch; do
    patch --quiet --batch --fuzz=0 -p1 -d "$tmp" < "$diff"
done
for file in "$tmp"/"$u"/*.[ch]; do cmp "$file" "$pkg/ucsi/${file##*/}"; done
cmp "$tmp/$t/thinkpad_acpi.c" "$pkg/lenovo/thinkpad_acpi.c"
echo 'Verified DKMS sources and both patches.'
for kernel in "$@"; do
    build="/lib/modules/$kernel/build"
    [[ -d $build ]] || { echo "Missing kernel-devel for $kernel" >&2; exit 1; }
    cp -R "$pkg" "$tmp/$kernel"
    make -s -j4 -C "$build" M="$tmp/$kernel" W=1 modules
    for module in lenovo/thinkpad_acpi ucsi/ucsi_acpi ucsi/typec_ucsi; do
        file="$tmp/$kernel/$module.ko"
        [[ $(modinfo -F e490_patch "$file") == 2.1 ]]
        [[ $(modinfo -F vermagic "$file") == "$kernel "* ]]
    done
    echo "Build passed for $kernel"
done
