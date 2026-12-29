# Why the E490 still thought it was plugged in

On one ThinkPad E490, unplugging USB-C sometimes left the port LED lit and Fedora reporting external power. The battery threshold readings also appeared to change when read in succession. Following those symptoms led to two separate driver workarounds and an unresolved firmware question.

**Current result.** DKMS 2.1 passed six ordinary plug cycles and two same-charger sleep cycles. It can recover a missed disconnect when AC goes offline. A charger swap during sleep can still leave USB Power Delivery (PD) details unavailable. The [test record](TESTING.md) separates installed-driver results from temporary experiments.

## 1. Following the LED down to the embedded controller

The problem occurred with the original Lenovo charger and a Ugreen 65 W charger, across cables, BIOS versions and Linux kernels. Unplugging worked in BIOS and GRUB. On Linux, blocking `ucsi_acpi` also avoided the symptom in testing. That narrowed the search to how Linux interacts with the platform through the USB Type-C Connector System Software Interface (UCSI).

The most useful clue came from comparing three signals during physical removal.

| After unplugging | What the trace showed | What 2.1 can do |
| --- | --- | --- |
| Original stuck state | AC and UCSI stayed online, the partner remained registered and the LED stayed on | Reduce exposure to the triggering requests. AC cannot signal a mismatch here. |
| Missed UCSI detach | AC went offline and the LED went out, but UCSI kept the partner | Query connector status and remove the stale partner when confirmed. |
| Normal detach | AC and UCSI went offline, the partner disappeared and the battery discharged | No recovery query needed. |

The ACPI tables map the AC-present flag `HPAC` to bit 4 of embedded controller (EC) byte `0x46`. In a failed trace, successful reads kept returning `0x14` through 15 seconds after removal. In a working trace they returned `0x04`. Other EC functions, including keyboard illumination and hotkeys, still worked in the failed state. This explains why refreshing the desktop indicator alone could not resolve it.

## 2. Two source queries and a 2.65-second stall

A Power Data Object (PDO) describes an available power profile. The Request Data Object (RDO) identifies the selected profile by its one-based position. Linux can know which profile was selected while still lacking the data needed to display its voltage.

Disabling source queries avoided the stuck LED. In one failing capture, Linux issued two identical partner source `GET_PDOS` requests about 747 ms apart. The first completed in 82.6 ms. The second took 2,650.4 ms and left the entire visible message buffer unchanged. No AC removal query (`_Q27`) followed unplugging in that capture.

The behavior depends on more than the number of reads. Two single-object reads about 9.85 seconds apart produced a valid second response and a clean detach. A later attempt to enumerate five profiles stalled on the fourth read despite two-second pauses. This is why the driver limits how much it asks for.

| Version | What changed | Limitation that drove the next test |
| --- | --- | --- |
| 1.0 | Reused the first response to avoid a duplicate source query | The LED could work while sysfs reported zero volts. |
| 2.0 | Waited five seconds, read the first PDO and requested the selected one two seconds later if needed | Sleep could invalidate otherwise useful information. A disconnect could go unreported. |
| 2.1 | Preserves validated data across a matching resume and checks AC against connector state in both directions | A replacement supply needs fresh data. Two supplies can also negotiate identical RDOs. |

Both test chargers negotiated 20 V at 3.25 A. Lenovo selected position 4 (`0x43851545`) and Ugreen position 5 (`0x53851545`). Those are contract limits. Battery charging power must be checked separately.

## 3. Why a completed command can still return bad data

The following example shows the first four bytes in ACPI shared memory. Only bytes covered by the length in the Command Completion Indicator (CCI) count as response data.

| Ugreen, offset zero | Bytes in memory order |
| --- | --- |
| Before the immediate single-PDO query | `00 52 2b 20` |
| After the query | `10 00 23 20` |
| Expected first PDO, confirmed by delayed reads | `2c 91 01 08` |

The first three bytes match the request that the EC firmware prepares. Asking for up to four objects changes the prefix to `10 00 83`. The fourth byte often matches the preceding status byte. The malformed word was already visible at the ACPI notification, before Linux decoded it.

A decoded Windows 11 trace summary from the same laptop also showed `10 00 83 20`. Windows deferred the connector acknowledgement during attachment and enabled notifications in stages during resume. Testing those changes separately on Linux still produced malformed data. One immediate query could return bad data and still allow a clean detach. That distinguishes the short malformed reply from the long stall.

### What the firmware evidence supports

Board documentation points to a Realtek RTS5455 family PD controller. The exact chip and firmware revision on this machine remain unverified. Static analysis of the EC image identified a request buffer, a status polling path with a 255-count budget and a block-read path. The extra time in the stalled transaction fits roughly 255 polling intervals. The trace did not expose the counter or the controller bus.

Several explanations remain possible, including a short response, reuse of scratch data or a timeout that leaves old data visible. Observing the request prefix in host memory cannot establish what the controller returned. A passive EC-to-controller bus capture would help separate these possibilities.

## 4. Sleep exposed a second disconnect problem

With the same charger left attached during deep sleep, keeping the validated PDOs avoided another risky read. After wake, the EC could report AC removal while the UCSI notification carried only an ACK completion (`0x20000000`). In both 2.1 same-charger sleep tests, the driver's follow-up status check confirmed removal and cleared the partner.

Swapping chargers during sleep was harder. The new RDO identified the change, but a fresh first read could return `10 00 23 59`. In separate offset experiments in both directions, combining bytes from different runs put the new charger's first PDO at byte index 11. No single trace established an 11-byte header. The origin of `0x59` is unknown. The driver discards invalid data instead of shifting bytes or reusing the old charger's voltage.

## 5. The threshold issue and the misleading LED

Alternating the two Lenovo ACPI threshold queries sometimes returned the preceding value. Serializing the calls and repeating each successful read produced ten consistent 80/100 pairs. The patch changes how Linux reads thresholds. It does not enforce a charging policy.

After a Windows session both Linux interfaces agreed on 95/100. The trace did not identify who changed the settings. With the start threshold back at 80%, the battery at 84% and Lenovo connected, AC was online, battery power was zero and the port LED was dark. Raising only the start threshold to 95% led to charging within about five seconds. Battery power reached 22.35 W, stored energy increased and the LED came on without reconnecting the charger.

That observation changed how we tested. We now check AC, the UCSI partner, battery energy and the LED separately. An LED that never lit cannot demonstrate a successful transition on unplug.

## 6. Can the five-second wait be shortened?

[Five single-read trials](TESTING.md#delay-sweep) produced three malformed replies and two correct ones. The strongest difference was the time since the preceding ACK. The failures followed it by 55–112 microseconds. The successes followed it by 527 and 944 milliseconds. The successful runs also completed more initialization commands before the read.

A useful next experiment would vary a minimum quiet interval after UCSI activity while recording time since attachment and the commands that ran. Repeating each case on both chargers would help separate elapsed time from command ordering. The current [UCSI patch](patches/0002-delayed-pdos.patch) retains the five-second initial delay and two-second spacing. The sweep tested only the first PDO.
