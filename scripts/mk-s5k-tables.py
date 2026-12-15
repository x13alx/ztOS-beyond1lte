#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12
"""mk-s5k-tables : fabrique, à la construction, les tables de registres de
l'ultra grand-angle (S5K3P9) que charge zcam-s5k-b1lte (request_firmware,
« ztos/s5k3p9-b1lte.bin »). Les tables ne sont jamais dans Git
(etude-camera-plan.md section 4) : elles sont lues dans l'en-tête GPL de
Samsung fimc-is-cis-3p9-setA.h du noyau a412cfa, dont l'empreinte est
épinglée ici (un autre fichier est refusé).

    python3 mk-s5k-tables.py SETA_H SORTIE            (S5K3P9, comme avant)
    python3 mk-s5k-tables.py s5k2l4 SETA_H SORTIE     (S5K2L4, 2026-12-14)

Tables, dans l'ordre du pilote : sensor_3p9_setfile_A_Global,
sensor_3p9_setfile_A_2304x1728_60fps, sensor_3p9_setfile_A_dualsync_Master
(fimc-is-cis-3p9.c : mode_change, live focus éteint). Entrées de Samsung
(adresse, valeur, longueur) ; I2C_MODE_DELAY (0xF0000003) devient
(0xffff, microsecondes, 0) ; une rafale (I2C_MODE_BURST_ADDR 0x6F12 puis
I2C_MODE_BURST_DATA) devient une écriture de 2 octets vers 0x6F12 par mot,
dans l'ordre (la table globale en a une de 280 mots).
Format : voir zcam_tables_check() dans zcam-s5k-b1lte.c.

S5K2L4 (grand-angle principal, 0.6, shell 12, lot 3 de
docs/versions/06-journal-s12-camera.md) : depuis fimc-is-cis-2l4-setA.h
(a412cfa, empreinte épinglée ; le jeu A est le seul construit pour le S10,
révisions 0xa002 et 0xa102, fimc-is-cis-2l4.c l.405-427). Trois tables :
  0. sensor_2l4_setfile_A_Reset_TnP, un délai de 3 ms, puis
     sensor_2l4_setfile_A_Global : ce que fait
     sensor_2l4_cis_set_global_setting_internal (l.776-802), chaque appel de
     sensor_cis_set_registers commençant par 3 ms d'attente (fimc-is-cis.c) ;
  1. sensor_2l4_setfile_A_4032x3024_30fps (mode_change, l.1050-1056) ;
  2. le passage en bas bruit LN2 que mode_change fait ensuite pour ce mode
     (sensor_2l4_cis_set_lownoise_mode_change, l.1087-1248 ; écritures l.1120, 1154-1157, 1166-1167, 1236 ; cas LN2, avec
     les deux lignes CAMERA_REAR2 que la configuration du S10 définit :
     fimc-is-vendor-config_bss_v01.h l.10) : écrit ici depuis le code C de
     Samsung, pas depuis l'en-tête.
"""
import hashlib
import re
import struct
import sys

SETA_SHA256 = "59e9e8cb37226cf3b25400e3180f6a0ab8d96ceada3164a0b3fa5a89156afac5"
TABLES = ("sensor_3p9_setfile_A_Global",
          "sensor_3p9_setfile_A_2304x1728_60fps",
          "sensor_3p9_setfile_A_dualsync_Master")
MODEL, REVISION = 0x3109, 0xa101
MAGIC = b"ZTS5K\0\0\1"
I2C_MODE_DELAY = 0xF0000003


def table(texte, nom):
    m = re.search(r"const u32 " + re.escape(nom) + r"\[\] = \{(.*?)\n\};", texte, re.S)
    if not m:
        raise SystemExit(f"table absente : {nom}")
    corps = re.sub(r"/\*.*?\*/", "", m.group(1), flags=re.S)
    mots = [x.strip() for x in corps.replace("\n", ",").split(",") if x.strip()]
    if len(mots) % 3:
        raise SystemExit(f"{nom} : {len(mots)} mots, pas un multiple de 3")
    out = []
    port = None
    for i in range(0, len(mots), 3):
        a, v, n = mots[i:i + 3]
        v, n = int(v, 0), int(n, 0)
        if a == "I2C_MODE_BURST_ADDR":
            # fimc-is-cis.c l.88-107, fimc-is-helper-i2c.c l.424-470 : les
            # BURST_DATA qui suivent partent en une transaction vers ce port
            # (0x6F12, auto-incrémenté) ; B0 les écrit une à une, nous aussi
            if v != 0x6F12 or n != 2:
                raise SystemExit(f"{nom} : rafale vers {v:#x} refusée")
            port = v
            continue
        if a == "I2C_MODE_BURST_DATA":
            if port is None or n != 2 or v > 0xffff:
                raise SystemExit(f"{nom} : donnée de rafale hors rafale")
            out.append((port, v, 2))
            continue
        port = None
        a = I2C_MODE_DELAY if a == "I2C_MODE_DELAY" else int(a, 0)
        if a == I2C_MODE_DELAY:
            if n != 0 or v > 65000:
                raise SystemExit(f"{nom} : délai {v} refusé")
            out.append((0xffff, v, 0))
        elif a > 0xfffe or n not in (1, 2) or (n == 1 and v > 0xff) or v > 0xffff:
            raise SystemExit(f"{nom} : entrée refusée ({a:#x}, {v:#x}, {n})")
        else:
            out.append((a, v, n))
    return out


# S5K2L4 : en-tête de Samsung, identité, jeu A
SETA_2L4_SHA256 = "858bcedcff68dcd4671a09234a959a36a82ded6b5903ca6f07fa448c95362c7b"
MODEL_2L4, REVISION_2L4 = 0x20c4, 0xa002
# fimc-is-cis-2l4.c l.1120, 1154-1157, 1166-1167, 1236 : maintien de groupe, page
# 0x2000, 0xFF22 = 1, 0x3012 = 0x0201 (LN2), CAMERA_REAR2 (30 i/s) :
# 0x0A7A = 0x0000, 0x0A7C = 0x00D0, fin du maintien
LN2_2L4 = [(0x0104, 0x0101, 2), (0x6028, 0x2000, 2), (0x602A, 0xFF22, 2),
           (0x6F12, 0x0001, 2), (0x3012, 0x0201, 2), (0x0A7A, 0x0000, 2),
           (0x0A7C, 0x00D0, 2), (0x0104, 0x0001, 2)]


def ecrire(sortie, model, revision, tables):
    data = MAGIC + struct.pack("<HHHH", model, revision, len(tables), 0)
    for nom, t in tables:
        data += struct.pack("<I", len(t))
        for a, v, n in t:
            data += struct.pack("<HHB", a, v, n)
        print(f"{nom} : {len(t)} entrées")
    open(sortie, "wb").write(data)
    print(f"{sortie} : {len(data)} octets, sha256 {hashlib.sha256(data).hexdigest()}")


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "s5k2l4":
        brut = open(sys.argv[2], "rb").read()
        if hashlib.sha256(brut).hexdigest() != SETA_2L4_SHA256:
            raise SystemExit("fimc-is-cis-2l4-setA.h : empreinte inattendue (pas celle de a412cfa)")
        texte = brut.decode("utf-8", "replace")
        glob = (table(texte, "sensor_2l4_setfile_A_Reset_TnP") + [(0xffff, 3000, 0)] +
                table(texte, "sensor_2l4_setfile_A_Global"))
        ecrire(sys.argv[3], MODEL_2L4, REVISION_2L4,
               [("sensor_2l4_setfile_A_Reset_TnP + 3 ms + sensor_2l4_setfile_A_Global", glob),
                ("sensor_2l4_setfile_A_4032x3024_30fps",
                 table(texte, "sensor_2l4_setfile_A_4032x3024_30fps")),
                ("LN2 (fimc-is-cis-2l4.c, CAMERA_REAR2)", LN2_2L4)])
        return
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    brut = open(sys.argv[1], "rb").read()
    if hashlib.sha256(brut).hexdigest() != SETA_SHA256:
        raise SystemExit("fimc-is-cis-3p9-setA.h : empreinte inattendue (pas celle de a412cfa)")
    texte = brut.decode("utf-8", "replace")
    ecrire(sys.argv[2], MODEL, REVISION, [(nom, table(texte, nom)) for nom in TABLES])


if __name__ == "__main__":
    main()
