#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-13
# (lot « BOOT de sécurité », docs/etudes/etude-bt-adresse.md, section 6,
# correction B, décision de x13alx). Notre code.
"""btbcm: the BCM4375's default address marks the controller unconfigured.

Linux 7.3.7 (drivers/bluetooth/btbcm.c l.24-33 and l.124-133) sets
HCI_QUIRK_INVALID_BDADDR only for a list of default addresses. The Galaxy
S10's BCM4375B1 starts with 43:45:C0:00:1F:AC (read on the phone,
docs/etudes/etude-bt-adresse.md section 2), which is not in the list: the
controller came up "configured" with an address shared by every chip, and
public-addr had to remove its index first. With this address in the list it
comes up unconfigured, the way the other Broadcom chips do; public-addr then
goes through the normal open (set_bdaddr, 0xfc01) and the index is added.
Same form as the neighbours BDADDR_BCM4345C5 and BDADDR_BCM43341B (bdaddr_t
is little-endian: AC 1F 00 C0 45 43).

Applied to every profile, so that the source tree stays the same: without
BT (BT=0, the recovery) btbcm is not built. Idempotent (marker below).
"""
from pathlib import Path
import sys

MARK = 'BDADDR_BCM4375B1'
path = Path(sys.argv[1]) / 'drivers/bluetooth/btbcm.c'
s = path.read_text()
if MARK in s:
    print('patch-btbcm-bcm4375: already applied')
    sys.exit(0)

edits = [
    ('#define BDADDR_BCM43341B (&(bdaddr_t) {{0xac, 0x1f, 0x00, 0x1b, 0x34, 0x43}})\n',
     '#define BDADDR_BCM43341B (&(bdaddr_t) {{0xac, 0x1f, 0x00, 0x1b, 0x34, 0x43}})\n'
     '/* ztOS beyond1lte: Galaxy S10 (scripts/patch-btbcm-bcm4375.py) */\n'
     '#define BDADDR_BCM4375B1 (&(bdaddr_t) {{0xac, 0x1f, 0x00, 0xc0, 0x45, 0x43}})\n'),
    ('\t    !bacmp(&bda->bdaddr, BDADDR_BCM43341B)) {\n',
     '\t    !bacmp(&bda->bdaddr, BDADDR_BCM43341B) ||\n'
     '\t    !bacmp(&bda->bdaddr, BDADDR_BCM4375B1)) {\n'),
]
for old, new in edits:
    if s.count(old) != 1:
        sys.exit('patch-btbcm-bcm4375: no unique match in ' + str(path) + ': ' + old.strip())
    s = s.replace(old, new)
path.write_text(s)
print('patch-btbcm-bcm4375: applied')
