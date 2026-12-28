# E490 charging investigation

These observations come from one ThinkPad E490. They identify a sequence that avoided the failure on this machine. The firmware’s internal state and the underlying cause remain unknown.

## USB-C disconnect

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

The second partner source request or its timing is the strongest suspect. The final patch keeps notifications enabled and clears cached partner data on disconnect. If the cached PDO count is invalid, it skips registering those source capabilities. It adds no delay or extra refresh.

UCSI sometimes reported zero volts while the battery was gaining energy, or a request for PDO 5 when only one PDO was reported. An immediate refresh and a 500 ms delay did not resolve these inconsistencies. Docking, alternate modes, suspend and resume need further testing.

## Threshold reads

Alternating the ACPI methods BCTG and BCSG sometimes produced the preceding method’s result, even with a one-second pause. The low byte of 0x350 represents 80 and the stop value in 0x300 maps to 100. Ten consecutive paired reads with the patch returned the configured 80% start and 100% stop. This checks reporting only. Physical charging cutoff was not measured.

## Combined test

DKMS installed all three modules for Fedora 45 kernels 7.3.10-300.fc45.x86_64 and 7.3.11-300.fc45.x86_64. After rebooting into 7.3.11 without the experimental boot arguments, all three loaded build IDs matched the patched files. Both sysfs threshold interfaces reported 80/100 and the LED went out on unplugging.
