# ztOS for the Galaxy S10 (beyond1lte)

**In English.** An unofficial, community port of [ztOS](https://github.com/Zerone-Laboratories/ztOS), Zerone Laboratories' phone OS (the ztMETRO shell, with the look and motion of Windows Phone 8.1, on Arch Linux ARM and mainline Linux), to the **Samsung Galaxy S10 SM-G973F** (`beyond1lte`, Exynos 9820). It builds on the Galaxy S10 5G port [omonullOS](https://github.com/urinbayevoff/omonullos-beyondx), which runs on the same SoC.

Current version: **0.5.2.4 alpha** (Linux 7.3.7), installed on the test phone on 13 December 2026. Working: display (60 fps), touch, buttons, GPU (Panfrost), loudspeakers and earpiece, Wi-Fi, Bluetooth, torch, charging (5 V), battery, RTC, CPU frequency scaling, reboot and power-off, vibration. Partial: microphone; modem (registers on the 4G network and takes the SIM PIN code; data, SMS and calls not yet). New: a battery heat guard (alert at 45 °C, clean power-off at 55 °C). Not yet: camera, sensors, deep sleep, GPS. No images are distributed: you build your own. The documentation is in French: [state of the port](docs/etat.md), [changelog](CHANGELOG.md), [installation](docs/installation.md).

New in 0.5.2: **[ztOS Recovery 1.2](docs/recovery.md)**, the port's own recovery (touch, six languages, battery level, installs ztOS from a PC over USB with every piece verified, "keep my data" switch), and a **[new partition layout](docs/partitions.md)**: a read-only system in `system`, user data in `userdata`, installed on top of Samsung's stock firmware with our own `vbmeta`.

> ⚠️ Experimental, alpha. Installing wipes the phone's user data, needs an unlocked bootloader, and can brick the device if done wrong. No warranty ([LICENSE](LICENSE)).

---

## En français

**Portage communautaire et non officiel de ztOS pour le Samsung Galaxy S10 (SM-G973F, `beyond1lte`, Exynos 9820).**

ztOS est un système pour téléphone créé par [Zerone Laboratories](https://github.com/Zerone-Laboratories/ztOS) : le shell **ztMETRO**, inspiré de Windows Phone 8.1, sur Arch Linux ARM et un noyau Linux mainline. Ce dépôt n'est pas le projet ztOS lui-même. Il contient ce qu'il faut pour le faire tourner sur un Galaxy S10 : noyau, device tree, pilotes, couche appareil, correctifs du shell et scripts de construction.

> ⚠️ **Projet expérimental, en version alpha.** L'installation efface les données du téléphone, demande un bootloader déverrouillé et peut rendre l'appareil inutilisable en cas de mauvaise manipulation. Aucune garantie (voir [LICENSE](LICENSE)).

## État en bref

Version installée sur le téléphone de test : **0.5.2.4 alpha** (noyau Linux 7.3.7), depuis le 13 décembre 2026.

| Marche | Partiel | Pas encore |
|---|---|---|
| Écran (60 images/s), luminosité, tactile, boutons | Modem : inscription au réseau 4G et saisie du code PIN ; données, SMS et appels pas encore | Appareil photo, capteurs |
| GPU Mali-G76 (Panfrost) | Micro (très faible) | Veille profonde |
| Son : les deux haut-parleurs, l'écouteur | Charge rapide 9 V (simulation) | GPS, empreinte, NFC |
| Wi-Fi, Bluetooth, lampe, vibreur | Équilibre des haut-parleurs (l'écouteur plus fort que celui du bas) | |
| Charge 5 V, batterie, horloge | | |
| Fréquence du processeur, redémarrage, extinction | | |

Le détail, fonction par fonction : **[docs/etat.md](docs/etat.md)**. Les changements de chaque version : **[CHANGELOG.md](CHANGELOG.md)**.

## Ce que ce portage ajoute à ztOS

- Un **noyau mainline** (7.3.7) avec le device tree du S10 et des pilotes portés : affichage (`bx-decon`), son (ABOX, CS35L40), UFS, PMIC et RTC, PCIe et Wi-Fi BCM4375, hub de capteurs, modem.
- Une **couche appareil** (`devices/samsung-beyond1lte`) : services de démarrage ; gestion de la charge, de l'énergie et de la batterie ; fréquence du processeur ; garde-fous qui empêchent une boucle de démarrage quand un pilote plante.
- Des **correctifs de ztMETRO** (`devices/samsung-beyond1lte/patches/ztmetro`) :
  - interface en français, anglais (y compris Royaume-Uni) et allemand ;
  - code de verrouillage à 6 chiffres ;
  - notifications en cartes, capture d'écran ;
  - menu marche/arrêt, mode d'énergie, bouton Bixby configurable ;
  - Enregistreur, contrôle de la lecture, réglages du réseau mobile.
- Une **installation avec Odin seul**, sans jamais toucher aux partitions de démarrage protégées ([docs/installation.md](docs/installation.md)).
- Depuis la 0.5.2, installée sur le téléphone de test le 13 décembre 2026 :
  - **ztOS Recovery 1.2**, notre propre recovery : tactile, six langues, niveau de batterie, écran au repos après une minute, installation de ztOS depuis le PC par USB, vérifiée tranche par tranche, interrupteur « garder mes données » ([docs/recovery.md](docs/recovery.md)) ;
  - un **nouveau partitionnement** : système en lecture seule dans `system`, données dans `userdata`, installation depuis la ROM d'origine de Samsung, avec notre propre `vbmeta` ([docs/partitions.md](docs/partitions.md)).
- Depuis la 0.5.2.4, du même jour :
  - **Bluetooth** qui marche ;
  - **modem** inscrit au réseau 4G, avec la saisie du code PIN de la SIM dans les Paramètres ;
  - **garde de chaleur de la batterie** : alerte (notification et vibration) à 45 °C, arrêt propre à 55 °C.

## Organisation

| Dossier | Contenu |
|---|---|
| `kernel/beyond1lte/` | device tree, pilotes, initramfs (`zboot`), scripts de démarrage |
| `devices/samsung-beyond1lte/` | couche appareil ztOS : `layer.sh`, fichiers posés dans l'image, correctifs de ztMETRO et du modem |
| `scripts/` | construction du BOOT et de l'image, écriture de USERDATA, correctifs du noyau, tests |
| `docs/` | état, installation, notes sur l'appareil, études matérielles |

Ce dépôt est un export, à chaque version, de l'atelier de travail privé. Les commentaires du code citent parfois des documents de cet atelier, qui ne sont pas publiés ici.

## Documentation

- [État fonction par fonction](docs/etat.md)
- [Changelog](CHANGELOG.md)
- [Installation](docs/installation.md)
- [L'appareil, et ses différences avec le S10 5G](docs/appareil.md)
- [ztOS recovery](docs/recovery.md) : la recovery du portage, éprouvée sur le téléphone de test (0.5.2)
- [Le nouveau partitionnement](docs/partitions.md) : système en lecture seule, données à part (0.5.2)
- Études matérielles : [son](docs/materiel/son.md), [GPU](docs/materiel/gpu.md), [modem](docs/materiel/modem.md), [noyau](docs/materiel/noyau.md)

## Crédits et licence

- [ztOS](https://github.com/Zerone-Laboratories/ztOS), Zerone Laboratories : le système et le shell ztMETRO.
- [omonullOS](https://github.com/urinbayevoff/omonullos-beyondx) : le portage du Galaxy S10 5G, même SoC, dont ce portage reprend la base.
- [omnipha/linux-exynos9820-upstream](https://github.com/omnipha/linux-exynos9820-upstream) : la table des broches de l'Exynos 9820.
- [uniLoader](https://github.com/ivoszbg/uniLoader), le noyau Linux, Arch Linux ARM, Mesa (Panfrost), et les sources Samsung publiées par LineageOS ([android_kernel_samsung_exynos9820](https://github.com/LineageOS/android_kernel_samsung_exynos9820)).

Licences :

- **scripts, initramfs, couche appareil** : GPL-3.0 ([LICENSE](LICENSE)), comme omonullOS et ztOS, dont une grande partie est reprise (chaque fichier repris indique sa provenance) ;
- **device trees** : GPL-2.0 OR BSD-3-Clause, selon leur en-tête SPDX, comme le noyau Linux ;
- **modules et correctifs du noyau** : GPL-2.0, selon leur en-tête ou le README de leur dossier (pour l'UFS : `kernel/beyond1lte/ufs/README.md`) ;
- **sons** : voir [CREDITS](CREDITS).

Aucun firmware Samsung, aucune image système et aucun fond d'écran ou son de Microsoft ou de Nokia n'est distribué ici. Les firmwares sont lus sur le téléphone lui-même.

Mainteneur : [x13alx](https://github.com/x13alx).
