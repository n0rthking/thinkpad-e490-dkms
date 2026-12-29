# E490 charging test record

For the history and firmware analysis, see [the investigation summary](INVESTIGATION.md). These observations come from one ThinkPad E490. They identify a sequence that avoided the failure on this machine. The firmware’s internal state and the underlying cause remain unknown.

## Initial USB-C disconnect experiments

The LED went out when unplugging in BIOS and GRUB. Under Linux the LED sometimes stayed lit and AC remained online. The problem occurred with the original Lenovo charger and a Ugreen 65 W charger using different cables. Booting with the ACPI UCSI driver blacklisted prevented the symptom in testing.

Tests with the same charger, port and cable narrowed the failure to the requests for USB Power Delivery capabilities. A PDO is a Power Data Object describing a power capability.

| Test | LED after unplugging |
| --- | --- |
| Stock driver | Stayed on |
| Changed notifications alone | Stayed on |
| Skipped PDO queries | Went out |
| Queried local capabilities only | Went out |
| Queried partner source capabilities twice, skipped partner sink query | Stayed on |
| Queried partner source capabilities once early, skipped partner sink query | Went out |
| Reused the first source response and kept normal sink queries | Went out across repeated tests |

The second partner source request or its timing is the strongest suspect. The 1.0 patch keeps notifications enabled and clears cached partner data on disconnect. If the cached PDO count is invalid, it skips registering those source capabilities. It adds no delay or extra refresh.

UCSI sometimes reported zero volts while the battery was gaining energy, or a request for PDO 5 when only one PDO was reported. An immediate refresh and a 500 ms delay did not resolve these inconsistencies. Later suspend tests are described below. Docking and alternate modes still need validation.

## Threshold reads

Alternating the ACPI methods BCTG and BCSG sometimes produced the preceding method’s result, even with a one-second pause. The low byte of 0x350 represents 80 and the stop value in 0x300 maps to 100. Ten consecutive paired reads with the patch returned the configured 80% start and 100% stop. This checks reporting only. Physical charging cutoff was not measured.

## Combined test on 1.0

DKMS installed all three modules for Fedora 45 kernels 7.3.10-300.fc45.x86_64 and 7.3.11-300.fc45.x86_64. After rebooting into 7.3.11 without the experimental boot arguments, all three loaded build IDs matched the patched files. Both sysfs threshold interfaces reported 80/100 and the LED went out on unplugging.

## 2.0 design and validation

A later five-read scan stalled on its fourth read even with two seconds between requests. A temporary prototype instead waited five seconds after connection and requested offset zero, then offset four two seconds later. The RDO 0x53851545 selected position five. Responses 0x0801912c and 0x00064145 decoded to 5 V at 3 A and 20 V at 3.25 A. The five sysfs fields matched, the LED went out and AC and UCSI were offline within five seconds.

2.0 schedules per-connector reads under the port lock. A generation counter rejects stale work after detach, suspend or a changed contract. Resume checks status even when there was no previous partner. The first and selected profiles are the only known entries. The maximums cover those entries only. Current and voltage describe the PD contract, not measured power. Unsupported profiles, slow reads and invalid replies can leave values at zero. Full partner PDO enumeration is disabled. Local port capabilities and notifications remain enabled.

### 2.0 and temporary prototype results

Three normal cycles per charger passed with DKMS 2.0. Lenovo selected position 4 and Ugreen position 5. Both negotiated 20 V at 3.25 A. On first unplug after a connected boot, AC went offline while UCSI kept the partner until the next resume. The first source read after S3 returned 0x59230010 at both five and ten seconds on Lenovo. The ten-second trace showed byte four changing from 0x20 to 0x59.

A separate Ugreen S3 prototype run kept the validated cache, issued no source reads after suspend and saw an ACK-only CCI of 0x20000000 at unplug. A targeted GET_CONNECTOR_STATUS 1.559 seconds after the AC disconnect query returned status 0x00035000 and RDO zero. The partner was gone by the two-second sample. A separate attempt without sleep is excluded from resume results. It showed AC online with no UCSI partner, motivating an attachment check.

## 2.1 hardware results

Fedora 45, kernel `7.3.11-300.fc45.x86_64`, BIOS 1.37, EC 1.23. The two chargers were the original Lenovo supply and a Ugreen 65 W supply with its other output empty.

| Installed 2.1 test | Observation |
| --- | --- |
| Three plug cycles per charger | All six passed the contract, disconnect and LED checks. |
| Deep sleep with the same supply throughout | Both chargers passed. `E490 kept` recorded the correct cached pair. Both disconnects logged `E490 check detach` with no partner left. |
| Boot connected to Lenovo | Correct 20 V / 3.25 A contract. AC went offline first. The follow-up status check cleared the stale UCSI partner. |
| Quick Lenovo to Ugreen change | Reconnect and offline samples passed. The script stopped on a blank final LED answer. The operator separately confirmed the LED went out. |
| Ugreen to Lenovo during deep sleep | **Incomplete recovery.** The driver rejected `0x59230010` at offset zero. The test stopped without a fresh contract. The LED went out on removal. |

The logs demonstrate the detach check. They do not establish that the driver recovered a missed attachment. A charging battery also does not establish that the cached voltage is correct.

## Temporary diagnostic modules

These experiments used temporary versions of `typec_ucsi`. They are separate from the installed 2.1 tests. Each immediate probe requested only the first source PDO. The staged resume test used a validated Ugreen contract before sleep and Lenovo on wake.

| Probe | Status read to request | Request to ACPI buffer read | Returned word | Detach check needed |
| --- | ---: | ---: | --- | --- |
| Ugreen, deferred connector ACK | 53.4 ms | 67.0 ms | `0x20230010` | No |
| Ugreen, normal ACK | 58.7 ms | 82.3 ms | `0x20230010` | No |
| Lenovo, staged resume notifications | 34.0 ms | 65.4 ms | `0x20230010` | Yes |

All three replies were invalid. The expected first words were `0x0801912c` for Ugreen and `0x0a11912c` for Lenovo. The staged test enabled command completion first and restored the full mask after the probe. It did not reproduce the entire Windows reset sequence.

### Delay sweep

Each row is one fresh Ugreen attachment using normal ACK order and a single offset-zero request (`0x400810010`). The timer used the connector work queue. The two measured gaps run from the first combined ACK notification and the final preceding ACK notification to command submission. The last column shows the four bytes decoded as a little-endian word.

| Scheduled (ms) | First ACK gap (ms) | Last ACK gap (ms) | Reply latency (ms) | PDO 1 |
| ---: | ---: | ---: | ---: | --- |
| 250 | 466.2 | 0.076 | 61.6 | `0x20230010` invalid |
| 500 | 706.8 | 0.112 | 56.9 | `0x20230010` invalid |
| 1000 | 1053.4 | 0.055 | 47.4 | `0x20230010` invalid |
| 2000 | 2041.9 | 527.495 | 68.1 | `0x0801912c` correct |
| 3000 | 3039.6 | 944.252 | 59.8 | `0x0801912c` correct |

All five reported `CCI=0x80000400`, lit the LED on attachment and cleared it on removal. AC and UCSI went offline without a logged recovery check. Connector status reads ran during every delay. Only the two successful runs also completed cable and alternate-mode queries before the probe. These single runs cannot establish a minimum reliable delay or validate a second read.

## Repeating the 2.1 hardware checks

Start unplugged. Run `python3 scripts/cycles.py --sleep` after reboot. Use KDE Sleep once with each charger, leaving it connected until prompted. The test verifies an actual deep-sleep transition, a retained contract and disconnection before moving to the other charger. The log records `E490 check attach` or `E490 check detach` when the recovery path actually runs. A passing ordinary cycle alone does not demonstrate recovery. Inspect any nonzero return or persistent mismatch.

1. Reboot unplugged, verify all three builds and check both threshold interfaces.
2. Run `python3 scripts/cycles.py` from the repository root with kernel journal access. Use one charger at a time with the other Ugreen output empty. Follow the prompts for three cycles per charger. The script compares a 15-second snapshot with the latest logged RDO and PDO pair, checks cache clearing and asks about the LED. A full battery or charge thresholds may prevent charging while online.
3. Boot with a charger connected. Wait 15 seconds and compare `cat /sys/class/power_supply/ucsi*/uevent` with `journalctl -k -b -g 'E490 PD|E490 skipped'`. Unplug and check that both online flags clear and the LED goes out.
4. Repeat the checks after suspend with the charger left attached, removed during sleep and connected during sleep. Check a quick disconnect before the five-second read and a reconnect with the other supply. Check for stale values or duplicate requests. A real contract change and dock behavior also need hardware coverage.

Stop testing if power stays online or the LED stays lit. Save the log and leave the port disconnected. The cycle script never reloads modules or writes to sysfs.
