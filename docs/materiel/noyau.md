# Noyau

Noyau **Linux mainline 7.3.7** (branche stable), depuis la 0.4.2. Avant : 7.1.0. Ajouts de la 0.5.1 : pilote RTC du PMIC, repos C2, gouverneur de fréquence, lampe (variables `RTC`, `PERIC`, `FLASH` de `build-boot-b1lte.sh`).

## Construction

`scripts/build-boot-b1lte.sh` construit l'image BOOT complète :

- le noyau, avec notre device tree (`kernel/beyond1lte/exynos9820-beyond1lte.dts` et ses `.dtsi`) ;
- un initramfs, `zboot` : console de secours, recherche des partitions par leur nom, chargement de l'UFS et de l'écran ;
- **uniLoader**, lancé par S-Boot à la place du noyau Samsung ;
- l'en-tête Android v1 repris du `boot.img` d'origine du téléphone.

Chaque profil a des options figées, sans drapeau libre :

| Profil | Rôle |
|---|---|
| `root` | démarrage normal de ztOS |
| `flash` | console de secours qui écrit USERDATA |
| `rescue*`, `ufsro`, `superro` | profils de mise au point, avec le stockage en lecture seule |

## Correctifs du noyau

| Script | Fichiers | Rôle |
|---|---|---|
| `patch-suspend-mpidr.py` | `sleep.S`, `suspend.c` | identifiants des cœurs A55 (MPIDR) normalisés pour le contexte de veille |
| `patch-i2c-exynos5-late-irq.py` | `i2c-exynos5.c` | plus d'interruption tardive sur un message I2C expiré |
| `patch-touch-events.py` | `s6sy761.c` | format des événements du tactile Y771 |
| `patch-brcmfmac-4375.py` | `brcmfmac` | prise en charge du BCM4375 |
| `patch-brcmfmac-ordering.py` | `pcie.c` | ordre d'initialisation en PCIe |
| `patch-pinctrl-exynos9820.py` | `pinctrl-exynos-arm64.c` | table des broches de l'Exynos 9820, reprise d'omnipha/linux-exynos9820-upstream |
| Panfrost `0001` à `0006` | `drivers/gpu/drm/panfrost` | voir [gpu.md](gpu.md) |

## Pilotes hors arbre

| Module | Rôle |
|---|---|
| `bx-decon` | affichage par le DECON, 60 images/s |
| `ufs-exynos9820` | stockage UFS |
| `pcie-exynos9820` | PCIe, pour le Wi-Fi |
| `snd-zrn-abox-b1lte` | son ([son.md](son.md)) |
| `bcm4775-shub` | hub de capteurs (en cours) |

## Passage de 7.1 à 7.3.7

La branche 7.1 n'était plus suivie par kernel.org. Sur 7.3.7, tous les correctifs s'appliquent sans décalage, sauf deux pour Panfrost : `0005` est devenu inutile (le noyau fait la même chose de lui-même) et `0006` a été recalé d'une ligne. Les 51 symboles que les modules prennent au noyau existent tous en 7.3.7. Résultat mesuré : le GPU est 6 % plus rapide qu'en 7.1.
