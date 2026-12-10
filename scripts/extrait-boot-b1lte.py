#!/usr/bin/env python3
"""Extrait d'un BOOT ztOS (en-tête Android v1) le noyau qu'uniLoader y porte.

  extrait-boot-b1lte.py <boot.img> <arbre.dtb> <dossier>

Écrit le 2026-12-06 pour l'essai 2.1 de l'écran de charge
(docs/seances/essai-ecran-charge.md) : reconstruire un BOOT déjà construit en ne
changeant que le code d'uniLoader, sans recompiler le noyau (règle 13).

Écrit dans <dossier> :
  uniLoader.ref  la charge utile du BOOT, c'est-à-dire uniLoader tel que
                 construit (noyau et arbre compris) ;
  Image.max      de l'en-tête arm64 du noyau jusqu'au début de l'arbre : le
                 noyau, suivi du remplissage de l'alignement à 4096
                 d'uniLoader (linker.lds.S, sections .kernel et .dtb) ;
  longueurs      les longueurs possibles du noyau, une par ligne, en octets :
                 multiples de 0x200 (_edata aligné sur PECOFF_FILE_ALIGNMENT,
                 arch/arm64/kernel/vmlinux.lds.S de Linux 7.3.7, l.165-169)
                 depuis le dernier octet non nul. La bonne est celle avec
                 laquelle uniLoader redonne uniLoader.ref à l'octet près :
                 c'est build-boot-essai-charge.sh qui le vérifie.

Refuse (code 1) si l'en-tête n'est pas un en-tête Android, si l'arbre donné
n'est pas trouvé exactement une fois à une frontière de 4096, ou si un seul
en-tête de noyau arm64 (« ARM\\x64 » à +0x38) n'est pas trouvé avant lui.
"""
import struct
import sys
from pathlib import Path

FMT = "<8sIIIIIIIIII16s512s32s1024sIQI"	# boot_img_hdr_v1, comme mkboot-v1.py

if len(sys.argv) != 4:
    sys.exit(__doc__)
img = Path(sys.argv[1]).read_bytes()
dtb = Path(sys.argv[2]).read_bytes()
out = Path(sys.argv[3])

h = struct.unpack_from(FMT, img)
magic, ksz, page = h[0], h[1], h[8]
if magic != b"ANDROID!":
    sys.exit("extrait : en-tête Android absent")
u = img[page:page + ksz]
if len(u) != ksz or ksz == 0:
    sys.exit("extrait : charge utile tronquée")
if len(dtb) < 40 or dtb[:4] != b"\xd0\x0d\xfe\xed":
    sys.exit("extrait : l'arbre donné n'est pas un DTB")

pos = [o for o in range(0, len(u), 4096) if u[o:o + len(dtb)] == dtb]
if len(pos) != 1:
    sys.exit(f"extrait : arbre trouvé {len(pos)} fois (1 attendu)")
doff = pos[0]

ks = [o for o in range(0, doff, 4096) if u[o + 0x38:o + 0x3c] == b"ARM\x64"]
if len(ks) != 1:
    sys.exit(f"extrait : en-tête de noyau arm64 trouvé {len(ks)} fois (1 attendu)")
koff = ks[0]

k = u[koff:doff]
nz = len(k.rstrip(b"\0"))
lens = list(range((nz + 0x1ff) // 0x200 * 0x200, len(k) + 1, 0x200))
if not lens:
    sys.exit("extrait : aucune longueur possible pour le noyau")

out.mkdir(parents=True, exist_ok=True)
(out / "uniLoader.ref").write_bytes(u)
(out / "Image.max").write_bytes(k)
(out / "longueurs").write_text("".join(f"{n}\n" for n in lens))
print(f"extrait : uniLoader {ksz} octets ; noyau à {koff:#x}, arbre à {doff:#x} ; "
      f"dernier octet non nul du noyau à {nz:#x} ; {len(lens)} longueur(s) possible(s)")
