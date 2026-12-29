#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
result=0
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
k=${1:-$(uname -r)}
echo "Checking $k"
for m in thinkpad_acpi ucsi_acpi typec_ucsi; do
 f=$(modinfo -k "$k" -n "$m")
 printf '%s: %s ' "$m" "$f"
 [[ $(modinfo -F e490_patch "$f") == 2.1 ]] || { echo 'patch missing'; exit 1; }
 echo 'patched on disk'
 if [[ $k == "$(uname -r)" ]]; then
  if [[ -d /sys/module/$m ]]; then
   id=$(tail -c20 /sys/module/"$m"/notes/.note.gnu.build-id | od -An -tx1 | tr -d ' \n')
   case $f in
    *.xz) xzcat "$f" ;;
    *.zst) zstdcat "$f" ;;
    *.gz) gzip -dc "$f" ;;
    *) cat "$f" ;;
   esac > "$tmp"
   fileid=$(readelf -n "$tmp"|awk '/Build ID:/{print $3}')
   if [[ $fileid == "$id" ]]; then echo '  loaded build matches'; else echo '  loaded build differs'; result=1; fi
  else echo '  not loaded'; result=1; fi
 fi
done
exit "$result"
