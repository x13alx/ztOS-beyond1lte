# Installation

> ⚠️ **À lire en entier avant de commencer.** L'installation efface toute la partition USERDATA du téléphone (applis, photos, comptes). Elle demande un bootloader déverrouillé : Knox est alors déclenché, définitivement. Un geste de travers peut rendre le téléphone inutilisable. Le projet est en alpha et ne s'adresse qu'à un téléphone de test.

Aucune image prête à flasher n'est publiée : il faut construire le BOOT et l'image système soi-même, à partir de ce dépôt.

## Règles de sécurité

Elles valent pour toute l'installation, et ensuite.

1. **Ne jamais flasher `sboot.bin`, ni aucune partition de démarrage** autre que BOOT (`bootloader`, `cm`, `up_param`…). Sur l'Exynos 9820, un `sboot.bin` flashé seul rend le téléphone définitivement inutilisable.
2. **Sauvegarder avant tout**, avec un téléphone rooté :
   - EFS, `sec_efs` et `cpefs` (IMEI, calibration du modem) ;
   - `boot.img` et la recovery d'origine ;
   - le firmware Samsung complet, pris sur les serveurs officiels.

   Ces sauvegardes restent sur votre PC, jamais dans un dépôt.
3. **Désigner une partition par son nom** (PARTNAME), jamais par un chemin fixe du type `/dev/block/sdaNN` : la numérotation varie d'une ROM à l'autre.

## Ce qu'il faut

**Téléphone**

- Un Galaxy S10 **SM-G973F** (`beyond1lte`), bootloader déverrouillé.
- Une recovery fonctionnelle (celle d'une ROM comme LineageOS ou Evolution X, ou TWRP), pour sortir d'un démarrage raté.

> Le S10 5G (`beyondx`), le S10e et le S10+ sont des appareils différents. Rien de ce dépôt ne doit y être flashé.

**PC**

- **Linux** (ou WSL2 sous Windows) pour construire : chaîne de compilation aarch64, `qemu-user-static` pour l'image arm64, `zstd`, `curl`, Python 3.
- **Odin** (Windows) pour flasher BOOT.
- Un client **telnet** (PuTTY sous Windows) : la console de secours du téléphone répond sur `172.16.42.1`, port 23, par le câble USB.

**Sources, hors du dépôt**

| Élément | Où | Rôle |
|---|---|---|
| Linux 7.3.7 | kernel.org, avec ses signatures | noyau |
| uniLoader, commit `e7c9d7b` | [ivoszbg/uniLoader](https://github.com/ivoszbg/uniLoader) | chargeur lancé par S-Boot |
| omonullOS, commit `b05e159` | [urinbayevoff/omonullos-beyondx](https://github.com/urinbayevoff/omonullos-beyondx) | ztMETRO, applis et surcouches de ztOS |
| Arch Linux ARM aarch64 | archlinuxarm.org (signature vérifiée par le script) | système de base |
| Fonds et sonneries de ztOS, commit `b3bff47` | dépôt de ztOS, `prebuilts/ztos-media/` (23 morceaux) | thème du shell ; option `--media` |
| Votre `boot.img` d'origine | votre sauvegarde | en-tête Android repris pour le BOOT |

Les chemins attendus et les variables qui les changent (`WORK`, `KVER`, `UNILOADER`, `REF`, `BX`, `WORKDIR`) sont décrits en tête de `scripts/build-boot-b1lte.sh` et `scripts/build-b1lte-image.sh`.

> **Fonds et sonneries** : ils appartiennent à Microsoft et à Nokia. L'image qui les contient est **pour votre seul téléphone** : ne la redistribuez pas.

## 1. Construire (0.5.1)

1. **Les BOOT**. Les options de la 0.5.1 : RTC du noyau, broches PERIC, lampe ; caméra, hub, Bluetooth et binder coupés. `FLASH_I2C_HZ` est l'horloge du bus de la lampe, lue sur le téléphone.
   ```
   export RTC=1 PERIC=1 FLASH=1 FLASH_I2C_HZ=200000000 HUB=0 CAM=0 BT=0 BINDER=0 SWRESET=1
   bash scripts/build-boot-b1lte.sh b1lte-root root
   bash scripts/build-boot-b1lte.sh b1lte-root-dry root dry
   unset RTC FLASH FLASH_I2C_HZ HUB CAM BT BINDER
   PERIC=0 SWRESET=1 bash scripts/build-boot-b1lte.sh b1lte-flash flash
   ```
   - `b1lte-root` : démarrage normal, charge réelle.
   - `b1lte-root-dry` : secours, charge en simulation.
   - `b1lte-flash` : console de secours qui écrit USERDATA.

   Chaque BOOT sort avec la version du noyau (`.kernel`) ; le BOOT normal, avec le dossier de ses modules (`b1lte-root.modules`).
2. **L'image système**, avec les modules du BOOT normal et le cache des fonds et sonneries :
   ```
   sudo bash scripts/build-b1lte-image.sh --modules CHEMIN/b1lte-root.modules --media CHEMIN/ztos-media --out ztos.img
   ```
   Attendu à la fin : `B1LTE_IMAGE_OK`. Sortie : `ztos.img` (ext4 de 8 Gio, étiquette `ZR_ARCH`) et `ztos.img.zst`. Compter 15 à 25 minutes.
3. **Les archives Odin** : chaque BOOT dans une archive `.tar` qui ne contient **que** `boot.img`.
   ```
   cp b1lte-flash.img boot.img && tar -H ustar -cf ztos-flash.tar boot.img
   cp b1lte-root.img boot.img && tar -H ustar -cf ztos-root.tar boot.img
   ```
   Vérifiez chaque archive avec `tar -tvf` : une seule ligne, `boot.img`.

Les scripts refusent de continuer à la moindre incohérence : empreintes, versions des modules, firmware Samsung qui entrerait dans l'image, cache des fonds incomplet.

## 2. Installer

1. **Mode téléchargement** : téléphone éteint, câble branché, Volume − et Bixby, puis brancher ; ou `adb reboot download`.
2. **Odin**, case **AP seule** → `ztos-flash.tar`, Start. Le journal d'Odin ne doit citer que `boot.img`, puis `PASS!`.
3. **Console de secours** : le téléphone démarre en mode texte. Ouvrez telnet vers `172.16.42.1`, port 23.
4. **Préparer l'écriture**, dans la console :
   ```
   zflash ecrire-userdata
   ```
   Il cherche USERDATA par son nom, affiche son périphérique et sa taille, puis attend le PC. **Arrêtez-vous** (Ctrl+C) si la taille ne correspond pas à la partition `userdata` de votre téléphone.
5. **Écrire l'image**, depuis le PC (Linux ou WSL) :
   ```
   bash scripts/flash-userdata.sh --effacer-tout ztos.img
   ```
   C'est le `.img`, pas le `.zst`. Attendu : `FLASH_USERDATA_OK`. En cas de coupure, relancez les deux commandes **sans** `--effacer-tout` : les morceaux déjà écrits sont sautés.
6. **Retour au mode téléchargement**, dans la console : `touch /run/zboot.nopet`. Le téléphone part dans la recovery au bout d'une trentaine de secondes ; choisissez « Reboot to bootloader ».
7. **Odin**, AP seule → `ztos-root.tar`, Start, `PASS!`. Le téléphone redémarre sur ztOS.
8. **Premier démarrage** : ztMETRO s'affiche. Le compte s'appelle `metro`, mot de passe initial `beyond1lte`. Paramètres demande de le changer tout de suite.

## Revenir à Android

ztOS n'écrit que BOOT et USERDATA. Les partitions `system`, `vendor` et `product` de la ROM précédente restent intactes. Pour revenir :

1. flashez votre `boot.img` d'origine avec Odin ;
2. faites une réinitialisation des données depuis la recovery, puisque USERDATA contient ztOS.

## En cas de problème

- **Pilote qui plante au démarrage** (GPU, Wi-Fi, son) : il n'est plus chargé aux démarrages suivants, pour éviter une boucle. Le téléphone démarre quand même ; voir [etat.md](etat.md), « Garde-fous ».
- **Écran noir après le démarrage** : la console de secours reste joignable par telnet, et la recovery par `touch /run/zboot.nopet`.
- **Plus rien ne démarre** : le mode téléchargement est dans le bootloader et ne peut pas être écrasé. Reflashez une archive BOOT connue, ou votre firmware Samsung complet.
