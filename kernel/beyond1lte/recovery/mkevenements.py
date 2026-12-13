#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Fabrique un fichier d'événements d'entrée (struct input_event, 24 octets) pour
l'essai de zrecovery (ZR_ESSAI, voir zr-main.c). Écrit pour ztOS beyond1lte, 2026-12-11.

  mkevenements.py SORTIE HAUTEUR_EN_UNITES mot...
"""
import struct, sys
# ev.py SORTIE mot... : vu vd p = touches ; t:X:Y = toucher puis lever (unités, écran 390 x H) ; g:X:Y0:Y1 = glisser ; a:MS = attente
out, H = sys.argv[1], float(sys.argv[2])
E = lambda t, c, v: struct.pack("<qqHHi", 0, 0, t, c, v)
SYN = E(0, 0, 0)
raw = lambda u, m: int(round(u / m * 4095))
b = b""
for w in sys.argv[3:]:
    if w in ("vu", "vd", "p"):
        code = {"vu": 115, "vd": 114, "p": 116}[w]
        b += E(1, code, 1) + SYN + E(1, code, 0) + SYN
    elif w[0] == "t":
        _, x, y = w.split(":")
        b += E(3, 0x2f, 0) + E(3, 0x39, 7) + E(3, 0x35, raw(float(x), 390)) + E(3, 0x36, raw(float(y), H)) + SYN
        b += E(3, 0x39, -1) + SYN
    elif w[0] == "g":
        _, x, y0, y1 = w.split(":")
        b += E(3, 0x2f, 0) + E(3, 0x39, 8) + E(3, 0x35, raw(float(x), 390)) + E(3, 0x36, raw(float(y0), H)) + SYN
        for i in range(1, 6):
            b += E(3, 0x36, raw(float(y0) + (float(y1) - float(y0)) * i / 5, H)) + SYN
        b += E(3, 0x39, -1) + SYN
    elif w[0] == "a":   # a:MS = MS millisecondes sans personne (EV_MSC, MSC_RAW)
        b += E(4, 3, int(w.split(":")[1])) + SYN
open(out, "wb").write(b)
