# Hôte UFS de l'Exynos 9820 (module externe `ufs-exynos9820.ko`)

Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx),
commit `b05e159`, `kernel/beyondx/ufs/`. Les quatre fichiers sont copiés **à
l'identique** (SHA-256 vérifiés le 2026-11-21) :

| Fichier | SHA-256 | Licence |
| --- | --- | --- |
| `exynos9820-ufs.c` | `8afa698dc75d94784f6836145bf64ac22eee69bec158fae39f03abff759a61b9` | GPL-2.0-or-later (SPDX l.1) |
| `ufs-cal-9820.c` | `5adffaeb2c0647628937d58bbe58424bdac7ba847ee9ecd411e65bc5873b19c8` | GPL-2.0 (noyau Samsung SM-G977N, `drivers/scsi/ufs/`) |
| `ufs-cal-9820.h` | `b2c22f6c0d3c4b60b0efe0fd8aaef1ccc3b2d8ad4d01cdc21e1acc454640b41d` | idem |
| `Kbuild` | `0d7048f58d79a04f550df3b15e2cf22ba694bb8931bfbdc5ec3d69d9b30e6f43` | |

- `exynos9820-ufs.c` : glue d'hôte du portage S9+ (`ufs-exynos9810.c`)
  adaptée au 9820 par beyondx ; elle tourne sur Linux 7.1 mainline, au-dessus
  de `ufshcd` (intégré au noyau).
- `ufs-cal-9820.c/.h` : calibration PHY/UniPro de Samsung, inchangée.
- Validé par beyondx sur le S10 5G (`docs/s10-5g/STATUS.md:15`, 2026-10-17) :
  HS-G3 x2, lectures vérifiées par SHA-256.

Utilisé pour ztOS beyond1lte par le profil `ufsro` de
`scripts/build-boot-b1lte.sh` (étape 8, 2026-11-21) : construit comme module
externe, **jamais chargé automatiquement** ; seul `/bin/zufs`
(`kernel/beyond1lte/zufs-b1lte.sh`) le charge, à la main, après avoir vérifié les
horloges de BLK_FSYS1 et installé la mise en lecture seule des disques.

Paramètre de carte : notre DT donne `samsung,brd-for-cal = 1` (BRD_SMDK,
repris de beyondx) ; l'arbre « live » du S10 donne `brd-for-cal = [10]`
(BRD_UNIV, `releves/06-live.dts` l.7638 ; `evt-ver = [01]` l.7637, comme le nôtre). Sans effet ici : la table de
`ufs-cal-9820.c` ne contient que des entrées `BRD_ALL` et `BRD_ZEBU`, comparées
par un ET binaire (l.794-801) ; 0x01 et 0x10 donnent la même calibration.
