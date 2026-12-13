#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Image de la partition RECOVERY du Galaxy S10 (beyond1lte) : la fabriquer, ou
en relire une.

  mkrecovery-b1lte.py faire --ref REF.img --kernel F [--ramdisk F]
                            [--cmdline "..."] --taille-partition N -o OUT.img
  mkrecovery-b1lte.py lire IMAGE [--taille-partition N]

Écrit pour ztOS beyond1lte, 2026-12-11 (docs/etudes/etude-partitions-distinctes.md,
section 11). Ce que le chargeur de démarrage exige d'une image de recovery,
d'après le portage andre4238/ztOS (d164c8a, README de l'appareil et
scripts/repack-recovery.py, lus en entier) : un en-tête Android v1 qui porte
une table matérielle jointe (recovery_dtbo, table « dt_table »), sinon
« DT Load Fail » ; puis un pied de vérification (AVB), sinon « AVB Fail ».

« faire » pose l'en-tête v1 et la table. REF est une image de recovery de CE
téléphone qui porte déjà cette table (notre sauvegarde de RECOVERY, ou le
recovery.img du paquet d'origine) : on en reprend les adresses de chargement
et la table, rien d'autre. L'identifiant de l'en-tête est le SHA-1 que calcule
mkbootimg (noyau, disque mémoire, second, table, chacun suivi de sa taille).
Le pied n'est PAS posé ici : c'est le travail de l'outil standard d'Android,
  avbtool add_hash_footer --image OUT.img --partition_name recovery \
      --partition_size N --algorithm SHA256_RSA4096 --key NOTRE_CLE.pem
« faire » refuse une image qui ne laisserait pas la place du pied.

« lire » ne modifie rien : il décrit l'en-tête, la table jointe et, si le
fichier a la taille d'une partition, le pied de vérification (drapeaux,
algorithme). Sert aussi à relire nos sauvegardes de BOOT, RECOVERY et VBMETA
pour savoir ce que le chargeur accepte aujourd'hui.

Aucune partition n'est lue ni écrite : seulement des fichiers.
"""
import argparse
import hashlib
import struct
import sys
from pathlib import Path

FMT = "<8sIIIIIIIIII16s512s32s1024sIQI"	# boot_img_hdr_v1
HDR = struct.calcsize(FMT)			# 1648
DT_MAGIC = bytes.fromhex("d7b7ab1e")		# dt_table_header, gros-boutiste
PIED_RESERVE = 1 << 20				# place gardée pour le pied et ses données


def die(msg):
    raise SystemExit(f"mkrecovery-b1lte: {msg}")


def pages(n, page):
    return (n + page - 1) // page * page


def entete(d, nom):
    if len(d) < HDR or d[:8] != b"ANDROID!":
        die(f"{nom} : pas une image de démarrage Android")
    f = struct.unpack_from(FMT, d)
    h = dict(zip(("magic", "ksz", "kaddr", "rsz", "raddr", "ssz", "saddr", "tags", "page",
                  "version", "os", "name", "cmdline", "id", "extra", "dsz", "doff", "hsz"), f))
    if h["version"] != 1 or h["hsz"] != HDR:
        die(f"{nom} : en-tête version {h['version']} (taille {h['hsz']}), attendu v1 ({HDR})")
    if h["page"] not in (2048, 4096):
        die(f"{nom} : taille de page {h['page']} inattendue")
    return h


def table(d, h, nom):
    """La table jointe : octets, et (nombre d'entrées, taille annoncée)."""
    if not h["dsz"]:
        die(f"{nom} : pas de table matérielle jointe (recovery_dtbo vide)")
    t = d[h["doff"]:h["doff"] + h["dsz"]]
    if len(t) != h["dsz"] or t[:4] != DT_MAGIC:
        die(f"{nom} : la table jointe n'a pas la signature d'une dt_table")
    total, _hs, _es, n = struct.unpack_from(">IIII", t, 4)
    return t, n, total


def identifiant(parts):
    sha = hashlib.sha1()
    for p in parts:
        sha.update(p)
        sha.update(struct.pack("<I", len(p)))
    return sha.digest()


def decoupe(d, h):
    p = h["page"]
    o = p
    k = d[o:o + h["ksz"]]; o += pages(h["ksz"], p)
    r = d[o:o + h["rsz"]]; o += pages(h["rsz"], p)
    s = d[o:o + h["ssz"]]; o += pages(h["ssz"], p)
    return k, r, s, o


def faire(a):
    ref = Path(a.ref).read_bytes()
    h = entete(ref, a.ref)
    dt, n, _ = table(ref, h, a.ref)
    kernel = Path(a.kernel).read_bytes()
    ramdisk = Path(a.ramdisk).read_bytes() if a.ramdisk else b""
    if not kernel:
        die("noyau vide")
    cmdline = h["cmdline"]
    if a.cmdline is not None:
        if len(a.cmdline.encode()) >= 512:
            die("ligne de commande de plus de 511 octets")
        cmdline = a.cmdline.encode()
    p = h["page"]
    doff = p + pages(len(kernel), p) + pages(len(ramdisk), p)
    hdr = struct.pack(FMT, b"ANDROID!", len(kernel), h["kaddr"], len(ramdisk), h["raddr"], 0,
                      h["saddr"], h["tags"], p, 1, h["os"], h["name"], cmdline,
                      identifiant((kernel, ramdisk, b"", dt)).ljust(32, b"\0"), h["extra"],
                      len(dt), doff, HDR)
    img = bytearray()
    for part in (hdr, kernel, ramdisk, dt):
        img += part + b"\0" * (pages(len(part), p) - len(part))
    if len(img) > a.taille_partition - PIED_RESERVE:
        die(f"image de {len(img)} octets : il faut laisser {PIED_RESERVE} octets au pied "
            f"dans une partition de {a.taille_partition}")
    Path(a.out).write_bytes(img)
    print(f"{a.out} : {len(img)} octets, page {p}, noyau {len(kernel)}, disque mémoire "
          f"{len(ramdisk)}, table jointe {len(dt)} octets ({n} entrées) à {doff}")
    print("reste à poser le pied de vérification (avbtool add_hash_footer), voir l'en-tête de ce script")


def lire(a):
    d = Path(a.image).read_bytes()
    nom = a.image
    ok = True
    if d[:8] == b"ANDROID!":
        h = entete(d, nom)
        k, r, s, fin = decoupe(d, h)
        print(f"en-tête : v{h['version']}, page {h['page']}, noyau {h['ksz']}, disque mémoire "
              f"{h['rsz']}, second {h['ssz']}")
        print(f"ligne de commande : {h['cmdline'].rstrip(bytes(1)).decode(errors='replace')!r}")
        dt = b""
        if h["dsz"]:
            dt, n, total = table(d, h, nom)
            print(f"table jointe : {h['dsz']} octets à {h['doff']}, {n} entrées, taille annoncée {total}"
                  + ("" if total == h["dsz"] else " (DIFFÉRENTE de la taille de l'en-tête)"))
            if h["doff"] != fin:
                print(f"ATTENTION : table à {h['doff']}, attendue à {fin}"); ok = False
        else:
            print("table jointe : AUCUNE (normal pour BOOT ; pour une recovery, le chargeur répond « DT Load Fail »)")
        calc = identifiant((k, r, s, dt)).ljust(32, b"\0")
        if h["id"] == calc:
            print("identifiant : conforme (SHA-1 de mkbootimg)")
        elif h["id"] == bytes(32):
            print("identifiant : à zéro")
        else:
            print("identifiant : NE correspond PAS au contenu"); ok = False
    elif d[:4] == b"AVB0":
        print("fichier : une partition de vérification (vbmeta)")
        vbmeta(d, 0)
    else:
        print("en-tête : ni image de démarrage Android, ni vbmeta")
    # pied : les 64 derniers octets de la partition
    if a.taille_partition and len(d) != a.taille_partition:
        print(f"pied : le fichier fait {len(d)} octets, pas la taille de la partition "
              f"({a.taille_partition}) : pied non cherché")
    elif len(d) >= 64 and d[-64:-60] == b"AVBf":
        maj, mino, taille, voff, vsz = struct.unpack_from(">IIQQQ", d, len(d) - 60)
        print(f"pied de vérification : présent (version {maj}.{mino}), image d'origine {taille} octets, "
              f"données à {voff} ({vsz} octets)")
        vbmeta(d, voff)
    elif d[:4] != b"AVB0":
        print("pied de vérification : AUCUN à la fin du fichier")
    return 0 if ok else 1


def vbmeta(d, o):
    if d[o:o + 4] != b"AVB0":
        print("  données de vérification : signature AVB0 absente"); return
    algo, = struct.unpack_from(">I", d, o + 28)
    pk_size, = struct.unpack_from(">Q", d, o + 72)
    rollback, = struct.unpack_from(">Q", d, o + 112)
    flags, = struct.unpack_from(">I", d, o + 120)
    noms = {0: "aucun (non signé)", 1: "SHA256_RSA2048", 2: "SHA256_RSA4096", 3: "SHA256_RSA8192",
            4: "SHA512_RSA2048", 5: "SHA512_RSA4096", 6: "SHA512_RSA8192"}
    sens = []
    if flags & 1: sens.append("hashtree désactivé")
    if flags & 2: sens.append("vérification désactivée")
    print(f"  algorithme : {noms.get(algo, algo)} ; clé publique : {pk_size} octets ; "
          f"indice de retour arrière : {rollback}")
    print(f"  flags = {flags}" + (f" ({', '.join(sens)})" if sens else " (vérification active)"))


def main():
    ap = argparse.ArgumentParser(description="image de RECOVERY du Galaxy S10 : faire ou lire")
    sub = ap.add_subparsers(dest="cmd", required=True)
    f = sub.add_parser("faire")
    f.add_argument("--ref", required=True)
    f.add_argument("--kernel", required=True)
    f.add_argument("--ramdisk")
    f.add_argument("--cmdline")
    f.add_argument("--taille-partition", type=int, required=True)
    f.add_argument("-o", "--out", required=True)
    l = sub.add_parser("lire")
    l.add_argument("image")
    l.add_argument("--taille-partition", type=int, default=0)
    a = ap.parse_args()
    if a.cmd == "faire":
        faire(a)
        return 0
    return lire(a)


if __name__ == "__main__":
    sys.exit(main())
