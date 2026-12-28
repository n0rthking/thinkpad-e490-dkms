#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Read-only, interactive E490 charger checks. Run after booting DKMS 2.0."""
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PS = Path('/sys/class/power_supply')
PARTNER = Path('/sys/class/typec/port0-partner')
FIELDS = ('VOLTAGE_MIN', 'VOLTAGE_MAX', 'VOLTAGE_NOW', 'CURRENT_MAX', 'CURRENT_NOW')
PD = re.compile(r'E490 PD rdo=([0-9a-f]+) first=([0-9a-f]+) selected=([0-9a-f]+) pos=(\d+)')
FILTER = 'E490 PD|E490 skipped|ucsi_acpi|UCSI_GET_PDOS|GET_CONNECTOR_STATUS|ACPI Error'


def read(path):
    return path.read_text().strip()


def snapshot():
    supply, = PS.glob('ucsi*/uevent')
    d = dict(line.split('=', 1) for line in read(supply).splitlines())
    return dict(ac=read(PS/'AC/online'), online=d['POWER_SUPPLY_ONLINE'],
                partner=PARTNER.exists(), battery=read(PS/'BAT0/status'),
                usb=d['POWER_SUPPLY_USB_TYPE'],
                values=[int(d['POWER_SUPPLY_'+key]) for key in FIELDS])


def expected(line):
    rdo, first, selected, pos = (int(x, 16) for x in line)
    if not 1 <= pos <= 7 or pos != (rdo >> 28 & 7):
        raise ValueError('Invalid RDO position')
    v0, v = [(x >> 10 & 1023) * 50000 for x in (first, selected)]
    a0, a = [(x & 1023) * 10000 for x in (first, selected)]
    req = (rdo >> 10 & 1023) * 10000
    if (first >> 30 or selected >> 30 or v0 != 5000000 or
            not 0 < req <= a <= 5000000 or not 0 < a0 <= 5000000 or
            (pos == 1 and first != selected) or (pos > 1 and not v0 < v <= 20000000)):
        raise ValueError('Unexpected fixed PDO or current')
    return [v0, max(v0, v), v, max(a0, a), req]


def journal(since):
    p = subprocess.run(['journalctl', '-q', '-k', '-b', '--no-pager', '-o', 'short-monotonic',
                        '--since', '@'+str(since), '-g', FILTER], text=True, capture_output=True)
    return p.stdout.strip() or p.stderr.strip() or 'No matching kernel records'


def offline(d):
    return (d['ac'] == d['online'] == '0' and not d['partner'] and
            d['battery'] != 'Charging' and not any(d['values']))


def main():
    if os.geteuid() == 0 or not sys.stdin.isatty():
        sys.exit('Run as your normal user in a terminal.')
    subprocess.run([ROOT/'verify.sh'], check=True)
    if not offline(snapshot()):
        sys.exit('Start unplugged with AC and UCSI offline and the cache cleared.')
    with tempfile.NamedTemporaryFile(mode='w', dir=ROOT, prefix='cycles-', suffix='.log',
                                     delete=False) as log:
        def record(*args):
            print(*args, flush=True)
            print(time.strftime('%FT%T%z'), *args, file=log, flush=True)

        def sample(label):
            d = snapshot()
            record(label, d)
            return d

        def thresholds():
            return {f.name: read(f) for f in sorted((PS/'BAT0').glob('charge*threshold'))}

        record('Saving', log.name, os.uname().release, FIELDS)
        initial = thresholds()
        record('Thresholds', initial)
        for cycle in range(1, 4):
            for charger in ('Lenovo', 'Ugreen'):
                record('Cycle', cycle, charger)
                if not offline(snapshot()):
                    sys.exit('Port not clear. Stop and review the log.')
                since = int(time.time())
                input(f'Plug in {charger} now, then press Enter. Keep connected until prompted. ')
                time.sleep(15)
                d = sample('attached')
                messages = journal(since)
                record(messages)
                matches = PD.findall(messages)
                ok = False
                if matches:
                    try:
                        values = expected(matches[-1])
                        record('Expected', values)
                        ok = (d['values'] == values and d['partner'] and
                              d['ac'] == d['online'] == '1' and '[PD]' in d['usb']
                              and 'E490 skipped' not in messages)
                    except ValueError as exc:
                        record(exc)
                record('Attached verified', ok, 'published contracts', len(matches))
                input('Unplug now, then press Enter. Leave disconnected. ')
                sample('unplugged')
                time.sleep(5)
                sample('after5s')
                time.sleep(10)
                after = sample('after15s')
                led = input('Is the USB-C charging LED OFF? [y/n] ').strip().lower()
                record('LED off', led)
                now = thresholds()
                record('Thresholds', now)
                if not (ok and offline(after) and led in ('y', 'yes') and now == initial):
                    record('STOP. Review this cycle before reconnecting.', journal(since))
                    return 1
                record('PASS', charger, cycle)
        record('PASS all six cycles')
    return 0


if __name__ == '__main__':
    sys.exit(main())
