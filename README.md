# ThinkPad E490 charging fixes for Fedora

Two experimental Linux driver workarounds for a ThinkPad E490 where the USB-C charging LED stayed on after unplugging and battery thresholds sometimes showed the wrong value.

| Symptom | Change |
| --- | --- |
| The LED stayed on and Linux still reported external power after unplugging. | [UCSI patch](patches/0002-delayed-pdos.patch) waits five seconds, reads the first fixed PDO, then reads the selected PDO two seconds later if needed. |
| Reading the start and stop thresholds alternately could return the previous value. | [ThinkPad ACPI patch](patches/0001-threshold-read.patch) serializes the reads and repeats each successful query. It leaves the configured thresholds unchanged. |

**Target hardware** is one Lenovo ThinkPad E490 (20N8) with BIOS `R0YET54P (1.37 )`, EC 1.23 and Fedora 45 x86_64. The installer and both workarounds check the exact vendor, model and BIOS strings. The package replaces three complete kernel modules. **DKMS 2.1 is an experimental candidate.** On this machine, 2.1 passed six ordinary plug cycles and one deep-sleep cycle per charger. **Swapping chargers during sleep can still leave voltage data unavailable.** Recovery from a missed attachment remains unconfirmed.

Read [the investigation from the first stuck LED through the timing experiments](INVESTIGATION.md) or go directly to the [2.1 hardware results](TESTING.md#21-hardware-results).

## Changes in 2.1

On resume the driver checks connector status and retains a validated pair of fixed PDOs if the sink contract still matches and no connection change is reported. A different RDO or a reported replacement triggers fresh discovery. An unreported swap between two supplies with identical RDOs can leave cached capabilities stale.

After boot, resume and AC changes, a one-second delayed check compares the AC supply with the first USB-C port. An unexpected online AC supply with no partner or offline AC with a connected PD sink triggers a connector status read. The driver suppresses duplicate requests for a persistent mismatch and uses the reported status to reconcile partner state. It cannot recover an EC that also leaves AC online after removal.

## Check the source and build without installing

Run from the repository root. The included [DKMS sources](thinkpad-e490-2.1/) already contain both patches. The standalone diffs use Linux kernel tree paths and are provided for review.

```bash
sudo dnf install dkms "kernel-devel-$(uname -r)" gcc make patch binutils elfutils-libelf-devel dwarves
./scripts/check.sh "$(uname -r)"
```

With no arguments, the check validates checksums, shell syntax and patch reversal and reapplication. Pass one or more kernel releases to also build in a temporary directory and check module metadata.

## Installation or upgrade from 2.0

Keep a working fallback kernel. Testing used Secure Boot disabled. With Secure Boot enabled, ensure the kernel trusts the DKMS signing key before relying on these modules. Loading external modules taints the kernel. Review the scripts before running them as root.

```bash
dkms status
cat /proc/cmdline
./install.sh --check
sudo ./install.sh
```

The installer accepts stock modules or an intact Fedora 2.0 DKMS installation. If the target kernel still uses 1.0, use the removal instructions from that version and verify stock module selection before installing 2.1. It builds 2.1 before switching the selected kernel, keeping the 2.0 build and leaving other kernels alone. Fedora DKMS can select 2.1 for future kernels. If 2.1 is already registered, check DKMS status and use the DKMS commands for additional kernels. Remove any experimental blacklist for `ucsi_acpi` from the intended boot entry before testing. The installer leaves GRUB unchanged.

The installer copies the sources to `/usr/src/thinkpad-e490-2.1`, registers them with DKMS, builds and installs for the running kernel, checks module selection and regenerates its initramfs. An optional full kernel release selects another installed kernel with matching development files. Reboot into the target kernel to activate the modules.

## Verify after reboot

```bash
./verify.sh
dkms status -m thinkpad-e490
grep . /sys/class/power_supply/BAT0/charge*threshold
grep . /sys/class/power_supply/*/online
```

Look for **loaded build matches** for all three modules. Start unplugged and run the [six-cycle test](TESTING.md) as your normal user.

```bash
python3 scripts/cycles.py --sleep
python3 scripts/cycles.py
```

The first test covers one deep sleep and detach per charger. The second alternates Lenovo and Ugreen three times. It saves a local ignored log and stops on a mismatch. Review the log before sharing it.

## Kernel updates and removal

DKMS attempts automatic rebuilds on compatible x86_64 kernels from 7.3.10 with the required configuration and matching kernel-devel. Before rebooting, run `./verify.sh <kernel-release>` to check the selected files on disk. Run it again without arguments after reboot to compare loaded build IDs.

**DKMS rebuilds a fixed source snapshot.** Review newer Fedora driver changes, including security fixes, and rebase or remove this package as needed. If a build fails, keep the working kernel and inspect the DKMS build log under `/var/lib/dkms/thinkpad-e490/2.1/`.

To remove version 2.1 from all kernels, run the following and reboot once the stock drivers are confirmed.

```bash
sudo ./remove.sh
```

The script backs up the source under `/var/lib/thinkpad-e490-removed.*` and rebuilds initramfs images for detected installations. If installation was interrupted, check `dkms status` and the selected module paths with `modinfo -n` before rebooting.

### Revert an upgrade to 2.0

If needed, boot the known working fallback kernel. Use the full release of the kernel you upgraded below. After removing 2.1 as above, verify that 2.0 is still built for that release, reinstall it and regenerate the image before booting the target. Removing 2.1 alone can leave stock drivers on that kernel. A registered 2.0 remains eligible for DKMS updates.

```bash
k=7.3.11-300.fc45.x86_64
dkms status -m thinkpad-e490
sudo dkms install thinkpad-e490/2.0 -k "$k" &&
  sudo depmod -a "$k" &&
  sudo dracut --force --kver "$k"
for m in thinkpad_acpi ucsi_acpi typec_ucsi; do modinfo -k "$k" -F e490_patch "$m"; done
```

Expect three 2.0 markers. If the upgrade failed midway, check DKMS status and the selected files before removing or reinstalling anything.

## Source and license

The baseline comes from Fedora’s signed `kernel-debuginfo-common-x86_64-7.3.10-300.fc45.x86_64.rpm`. The eleven imported driver files matched the corresponding 7.3.11-300.fc45 files. [Baseline checksums](scripts/base.sha256) use the original kernel paths. [Package checksums](SHA256SUMS) cover the patched DKMS tree.

Distributed under [GNU GPL version 2](LICENSE). Imported files retain their original copyright and license notices.
