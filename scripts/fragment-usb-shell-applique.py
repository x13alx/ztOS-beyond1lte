#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14
# (shell 11, suite 4 : le shell par USB de la recovery). Notre code.
"""Pose le crochet /etc/zrecovery/usb-shell dans le profil recovery de
scripts/build-boot-b1lte.sh (fichier carrefour du shell 1 : à sa demande).

Usage : fragment-usb-shell-applique.py BUILD_BOOT ZDATA

  BUILD_BOOT : scripts/build-boot-b1lte.sh (modifié sur place)
  ZDATA      : kernel/beyond1lte/zdata-b1lte.sh (ses deux lignes de modes et
               d'usage sont recopiées dans le contrôle de build-boot, qui les
               exige mot pour mot)

Trois changements, tout ou rien, idempotent (marque « usb-shell (shell 11 ») :
  1. la ligne de l'initramfs : file /etc/zrecovery/usb-shell … 0755 0 0 ;
  2. le contrôle « recovery : … absent ou en double » la compte aussi ;
  3. le contrôle des modes de zdata attend usb-etat et usb-effacer.
Avec le crochet dans l'image, initramfs/init n'ouvre plus le telnet : c'est
voulu (décision de x13alx du 2026-12-14, 17 h 05).
"""
from pathlib import Path
import sys

MARK = 'usb-shell (shell 11'
bb, zd = Path(sys.argv[1]), Path(sys.argv[2])
s = bb.read_text()
if MARK in s:
    sys.exit(0)
z = zd.read_text().splitlines()
modes = [l for l in z if l.endswith(') MODE=$1 ;;') and l.startswith('etat:1|')]
usage = [l for l in z if l.startswith('*) echo "usage : zdata etat |')]
if len(modes) != 1 or len(usage) != 1 or 'usb-effacer:1' not in modes[0] or 'zdata usb-effacer' not in usage[0]:
    sys.exit('fragment-usb-shell : modes usb-etat et usb-effacer absents de ' + str(zd))

edits = [
    ('file /etc/zrecovery/console $B1LTE/zrecovery-console.sh 0755 0 0\nEOF\n',
     'file /etc/zrecovery/console $B1LTE/zrecovery-console.sh 0755 0 0\n'
     'file /etc/zrecovery/usb-shell $B1LTE/zrecovery-usb-shell.sh 0755 0 0\nEOF\n'),
    ('\t\t"/etc/zrecovery/console $B1LTE/zrecovery-console.sh"; do\n',
     '\t\t"/etc/zrecovery/console $B1LTE/zrecovery-console.sh" "/etc/zrecovery/usb-shell $B1LTE/zrecovery-usb-shell.sh"; do\t# ' + MARK + ', 2026-12-14)\n'),
    ("\tgrep -qxF 'etat:1|creer-userdata:1|effacer-userdata:1|console-etat:1|nv-etat:1|console-on:1|console-off:1) MODE=$1 ;;' \"$zd\" &&\n",
     "\tgrep -qxF '" + modes[0] + "' \"$zd\" &&\n"),
    ("\t\tgrep -qxF '*) echo \"usage : zdata etat | zdata creer-userdata | zdata effacer-userdata | zdata console-etat | zdata nv-etat | zdata console-on | zdata console-off\" >&2; exit 2 ;;' \"$zd\" &&\n",
     "\t\tgrep -qxF '" + usage[0] + "' \"$zd\" &&\n"),
]
for old, new in edits:
    if s.count(old) != 1:
        sys.exit('fragment-usb-shell : %d occurrence(s) au lieu de 1 dans %s : %s'
                 % (s.count(old), bb, old.splitlines()[0][:90]))
    s = s.replace(old, new)
bb.write_text(s)
