#!/bin/bash
# Construit l'image BOOT de test du Galaxy S10 (beyond1lte) : noyau Linux 7.1
# mainline, initramfs zboot en console de secours, uniLoader (carte amont
# board-beyond1lte), en-tête Android v1 repris de NOTRE boot.img sauvegardé.
#
#   scripts/build-boot-b1lte.sh <nom> [profil] [dry|man|reel] [zboot.gpu=off] [zboot.decon=off]
#
# Après le profil, trois arguments facultatifs, dans n'importe quel ordre,
# reconnus à leur forme (ztOS 0.4.1, décisions de x13alx du 2026-11-26 ; voir
# options_supp) :
# - dry, man ou reel : zboot.chg pour les profils avec zchg. Profil root :
#   reel par défaut depuis la 0.4.5 (décision de x13alx du 2026-12-04 : charge
#   réelle d'office, zchg lancé par zchg-b1lte.service de l'image) ; dry =
#   BOOT de SECOURS en simulation ; man = essai à la main (C0 à C9). Autres
#   profils : dry seulement (défaut). on est toujours refusé. Voir choix_chg
#   ci-dessous.
# - zboot.gpu=off : image de secours sans GPU, profil root seulement. Voir
#   option_gpu ci-dessous.
# - zboot.decon=off (2026-12-03, docs/etudes/etude-cadence.md section 7) : image de
#   secours où l'écran reste à simpledrm (/bin/zdecon ne charge rien), profil
#   root seulement. Voir option_decon ci-dessous.
#
# Adapté pour ztOS beyond1lte (phase 2b, novembre 2026) du chemin
# --device beyondx de scripts/build-boot.sh d'omonullos-beyondx (GPL-3.0,
# commit b05e159). Les options sont FIGÉES par profil, sans drapeau libre :
#
#   commun à tous les profils :
#   framebuffer du bootloader (simple-framebuffer) au démarrage
#   --usb   DWC3 + PHY en modules, chargés par pre-usb.sh après contrôle
#   --muic  bus I2C du MAX77705 (i2c-exynos5 en module), zboot.muic=usb
#   --pet   wdt-pet.sh relance le watchdog d'uniLoader
#   zboot.rescue=1 (sauf le profil root)
#   --gpu et --wlan : profil root seulement ; PAS d'UFS sauf profils
#   ufsro, superro, root et flash
#   SCSI et MMC retirés de la configuration : aucun pilote de stockage
#   (exceptions : ufsro et superro, UFS en lecture seule ; root et flash, UFS en
#   lecture seule sauf userdata et son disque).
#
#   rescue1  (phase 2b, défaut) : maxcpus=1, zchg ABSENT, zboot.chg=off
#   rescue2a (phase 2d) : + --mem (exynos9820-beyond1lte-mem.dtsi)
#            + CONFIG_INITRAMFS_FORCE=y + zchg-b1lte en SIMULATION (zboot.chg=dry)
#   rescue2b : 2a + --smp (pas de maxcpus=1)
#   rescue2c : 2b + --keys + --touch + --decon (bx-decon, drm_dma_helper et,
#            depuis le 2026-12-04, backlight dans l'initramfs, chargés à la
#            main seulement)
#   acpmread : 2c + /bin/zacpm-b1lte (kernel/beyond1lte/zacpm-b1lte.sh) et
#            zboot.acpm=read : lecture de 0x58/0x60 par l'ACPM, AUCUNE
#            écriture PMIC (accord de x13alx, 2026-11-21). Rien ne le lance au
#            démarrage.
#   acpmon   : 2c + /bin/zacpm-b1lte et zboot.acpm=on : écriture des SEULS bits
#            7:6 de 0x58 (-> 10) et 0x60 (-> 11) du S2MPS19, par zacpm-b1lte
#            lancé à la main (accord explicite de x13alx, 2026-11-21).
#            zboot.acpm=on est refusé hors d'acpmon et de touchboot.
#   touchboot : acpmon + /bin/ztouch (kernel/beyond1lte/ztouch-b1lte.sh), lancé
#            au démarrage par pre-usb.sh après le chargement d'i2c-exynos5
#            (accord de x13alx, 2026-11-22 : images de test avec zboot.acpm=on
#            seulement, mêmes écritures 0x58/0x60 que validées à la main).
#            /bin/ztouch est refusé hors de ce profil et sans zboot.acpm=on.
#   ufsro    : 2c + UFS interne en LECTURE SEULE (étape 8, décision de x13alx,
#            2026-11-21) : exynos9820-beyond1lte-ufs.dtsi, ufshcd + sd
#            intégrés, module externe ufs-exynos9820.ko (kernel/beyond1lte/
#            ufs, chargé SEULEMENT par /bin/zufs, à la main), EROFS, loop,
#            UEVENT_HELPER (zufs met chaque sd* en lecture seule dès son
#            apparition). Ni sg, ni bsg, ni ufs-bsg (pas de commandes SCSI
#            ou UFS brutes), ni MMC, ni stockage USB. Pas de zacpm.
#   superro  : ufsro + /bin/zsuper (kernel/beyond1lte/zsuper-b1lte.sh, lecture
#            des métadonnées LP de sda25, étape 3 du plan d'installation,
#            2026-11-22), lancé à la main seulement : aucun script ne
#            l'appelle. /bin/zsuper est refusé sans UFS.
#   root     : l'image qui DÉMARRE ztOS (étape 7 du plan d'installation,
#            2026-11-22) : ufsro (sans zsuper) + zacpm-b1lte et zboot.acpm=on
#            + /bin/ztouch au démarrage (accord de x13alx pour ztOS installé,
#            2026-11-22) + zchg en simulation, et SANS zboot.rescue=1.
#            /etc/zboot/pre-root (kernel/beyond1lte/pre-root.sh) lance
#            « zufs root » : userdata (nom et taille) et son disque seuls
#            écrivables ; un seul ZR_ARCH, et c'est userdata. Au moindre
#            échec : tout en lecture seule, AUCUN montage, shell de secours.
#            CGROUP_BPF et BPF_SYSCALL (DeviceAllow des slices de la racine).
#            Depuis ztOS 0.4 (2026-11-24, décision de x13alx : un seul noyau),
#            root comprend aussi le Wi-Fi (l'ancien profil rootwlan, ci-dessous).
#            Depuis le 2026-12-03 (docs/etudes/etude-cadence.md section 7) : /bin/zdecon
#            (kernel/beyond1lte/zdecon-b1lte.sh), lancé par pre-root.sh une
#            fois la racine validée, charge backlight (2026-12-04,
#            docs/etudes/etude-luminosite.md), drm_dma_helper et bx-decon (déjà
#            dans l'initramfs, hors du fichier order) : l'écran passe de
#            simpledrm à bx-decon. zboot.decon=off (BOOT de secours) : rien
#            n'est chargé, simpledrm reste.
#   sysdata  : root, pour le système sur DEUX partitions en forme B
#            (2026-12-12, docs/etudes/etude-partitions-distinctes.md,
#            sections 15 et 16) : /etc/zboot/pre-root est
#            kernel/beyond1lte/pre-root-sysdata.sh (une partition system par
#            son nom et sa taille, un ZR_SYS dessus, un ZR_DATA ext4 sur
#            userdata, aucun ZR_ARCH), puis zroot_assemble : le système
#            (EROFS) est la racine en lecture seule, /etc en couche d'écriture
#            limitée, /var, /home et /root sur les données. OVERLAY_FS
#            intégré (pour /etc). Mêmes options d'essai que root. Le profil
#            root (ZR_ARCH, 0.5.1) ne change pas : pre-root.sh, overlay en
#            module.
#            Depuis le 2026-12-12 (après le premier démarrage en forme B) :
#            /bin/e2fsck (statique arm64, scripts/build-e2fsck-arm64.sh, en
#            cache hors dépôt : E2FSCK_BIN, ~/src/e2fsck-1.47.4-arm64/e2fsck)
#            et /etc/zboot/e2fsck.conf (kernel/beyond1lte/e2fsck-initramfs.conf) :
#            pre-root-sysdata.sh contrôle les données (e2fsck -p) avant de
#            les monter.
#   verrouram : rescue2c (base3) + /bin/zverrou (kernel/beyond1lte/
#            zverrou-b1lte.sh) + /lib/zboot/verrou.img.gz (ext4 vide fabriqué
#            ici par scripts/mkverrou-img.sh) : test du verrou sur notre
#            noyau, en RAM, lancé à la main (2026-11-22). AUCUN pilote de
#            stockage, ni zufs, ni pre-root, ni zacpm ; zboot.rescue=1.
#   flashram : base3 (rescue2c, comme verrouram, mais sans zverrou ni son
#            image) + /bin/zflash (kernel/beyond1lte/zflash-b1lte.sh), pour
#            « zflash ram » SEULEMENT : essai de l'écriture de USERDATA sur
#            un loop en RAM (étape 8, 2026-11-22). AUCUN pilote de stockage
#            (zflash ram refuse s'il voit un sd*), ni zufs, ni pre-root, ni
#            zacpm, ni zsuper, ni zverrou ; loop, ext4, tmpfs ; rescue=1.
#   flash    : ufsro + /bin/zflash, pour « zflash ecrire-userdata » (lancé à
#            la main, avec l'accord de x13alx) : zufs flash / flashok rendent
#            écrivables la seule userdata (nom et taille) et son disque.
#            Ni zsuper, ni pre-root, ni zacpm ; zboot.rescue=1.
#   /bin/zflash : profils flashram, flash et recovery seulement ; zflash-b1lte.sh doit
#            refuser tout lancement sans mot explicite (usage, code 2).
#   recoveryram : base3 (rescue2c : mémoire, cœurs, touches, tactile, écran)
#            + le tactile allumé comme dans touchboot et root (2026-12-12,
#            demande de x13alx : zacpm-b1lte, /bin/ztouch, zboot.acpm=on)
#            + /bin/zrecovery (kernel/beyond1lte/recovery, compilé ici,
#            statique arm64, sans avertissement) et /etc/zboot/rescue-ui
#            (kernel/beyond1lte/zrecovery-ram.sh) : rescue() de init lance
#            « zrecovery --sans-stockage » sur l'écran à la place du shell de tty0 ;
#            le shell reste joignable par telnet sur USB. La recovery d'essai
#            de la marche 7 (2026-12-12, docs/recovery/plan-de-construction.md
#            section 9). AUCUN pilote de stockage, ni zufs, ni pre-root, ni
#            zsuper, ni zverrou, ni zflash ; rescue=1.
#            Sort aussi l'uniLoader (OUT/NOM.uniloader) pour l'image de
#            RECOVERY (scripts/mkrecovery-b1lte.py faire, puis avbtool).
#   recovery : la recovery complète (2026-12-12, docs/recovery/
#            plan-de-construction.md section 14) : recoveryram + l'UFS
#            (comme le profil flash : pilotes intégrés, module de l'hôte,
#            /bin/zufs) + /bin/zflash (mot ecrire-system) + /bin/zdata
#            (kernel/beyond1lte/zdata-b1lte.sh) + /bin/mke2fs (statique
#            arm64, scripts/build-mke2fs-arm64.sh, en cache hors dépôt :
#            MKE2FS_BIN, ~/src/mke2fs-1.47.4-arm64/mke2fs) + les crochets
#            /etc/zrecovery/reinstall et reset (zrecovery-reinstall.sh,
#            zrecovery-reset.sh). /etc/zboot/rescue-ui est zrecovery-ui.sh :
#            zufs (tout en lecture seule), puis zrecovery. Ni pre-root, ni
#            zsuper, ni zverrou, ni zdecon ; rescue=1. Sort l'uniLoader comme
#            recoveryram. blkdiscard : l'applet de busybox (contrôlée), l'appel
#            BLKDISCARD est toujours dans le noyau. Recovery 1.2 : + /bin/zsha256
#            (kernel/beyond1lte/zsha256/, statique arm64, construit par
#            scripts/build-zsha256-arm64.sh dans un cache hors dépôt indexé
#            par ses sources : ZSHA256_BIN), les empreintes de zflash ;
#            zflash le compare à busybox à chaque démarrage.
#   Wi-Fi du profil root (--wlan ; BCM4375, 2026-11-23, d'abord le profil
#            rootwlan, fondu dans root en 0.4) : exynos9820-beyond1lte-
#            pcie.dtsi inclus ; PCI, PCI_MSI, PCI_EXYNOS=m (seulement pour le
#            cœur DesignWare), CFG80211=m, BRCMUTIL=m, BRCMFMAC=m (+ PCIE),
#            comme beyondx ; brcmfmac corrigé par scripts/patch-brcmfmac-
#            4375.py et patch-brcmfmac-ordering.py (appliqués à l'arbre pour
#            tous les profils, sans effet sans BRCMFMAC). Les modules
#            (pcie-exynos9820, de kernel/beyond1lte/pcie, dry=1 PAR DÉFAUT ;
#            cfg80211, brcmutil, brcmfmac, brcmfmac-wcc) ne vont PAS dans
#            l'initramfs : ils sortent dans OUT/NOM.modules (avec
#            kernel.release, kernel.build, boot.sha256, SHA256SUMS et, depuis
#            la 0.4.1, modules.builtin et modules.builtin.modinfo du noyau
#            et modules.order écrit pour eux, pour depmod), pour
#            build-b1lte-image.sh --modules. Dans la racine, seul zwlan-b1lte les
#            charge (interrupteur : zboot.wlan=off ou /etc/ztos/wlan.off) ;
#            zb1lte-premier-demarrage.conf les met sur liste noire.
#   GPU du profil root (--gpu ; ztOS 0.4, 2026-11-24, décisions de x13alx : un
#            seul noyau, Wi-Fi et GPU) : exynos9820-beyond1lte-gpu.dtsi inclus
#            (nœud gpu@18500000, samsung,pmu-syscon) ; DRM_PANFROST=m (et
#            DRM_SCHED=m) ; panfrost corrigé par kernel/beyond1lte/panfrost/
#            0001 à 0006 sur 7.1, panfrost/7.3/ (0001 à 0004 et 0006 rebasé ;
#            0005 inutile, docs/materiel/noyau-7.3.md) sur 7.3 (GPL-2.0-only :
#            AARCH64_4K, contrôle PMU, TTRX_921,
#            COHERENCY_ENABLE, panfrost_mmu_reset, paramètre dry, 1 PAR
#            DÉFAUT ; crédits dans chaque correctif), appliqués à l'arbre pour
#            tous les profils (sans effet sans DRM_PANFROST). gpu-sched.ko et
#            panfrost.ko sortent dans OUT/NOM.modules avec ceux du Wi-Fi, HORS
#            de l'initramfs ; dans la racine, seul zgpu-b1lte les charge
#            (simulation par défaut) ; liste noire : panfrost. Aucune
#            alimentation, aucun domaine, aucune table OPP : l'horloge reste
#            fixe à 156 MHz (S-Boot), la fréquence ne change que par l'APM,
#            plus tard. Sur la ligne de commande, seul zboot.gpu=off est
#            permis (ztOS 0.4.1, décision de x13alx : troisième argument,
#            profil root, pour une image de secours sans GPU) ; on et read
#            restent refusés (gpu.on est posé dans l'image par layer.sh).
#   Son du profil root (ztOS 0.4, 2026-11-24, docs/etudes/son-etude.md 3.2) : le
#            cœur du son en MODULES (SOUND, SND, SND_TIMER, SND_PCM ; SND_DUMMY
#            seulement pour tirer SND_PCM, jamais installé ; SND_SOC coupé ;
#            I2C_ALGOBIT=m), comme audio/beyondx/build.sh (b05e159) l.17-27 ;
#            construction REFUSÉE si une option intégrée (=y) hors SND_ change
#            par rapport au même profil sans le son. Rien dans le DT. Le pilote
#            snd-zrn-abox-b1lte (module externe, kernel/beyond1lte/son, dry=0 :
#            décision 3) et soundcore, snd, snd-timer, snd-pcm, i2c-algo-bit
#            sortent dans OUT/NOM.modules avec ceux du Wi-Fi et du GPU, HORS de
#            l'initramfs ; dans la racine, seul zson-b1lte les charge
#            (interrupteur : zboot.son=off à la main, ou /etc/ztos/son.off ;
#            zboot.son interdit dans la ligne de commande de l'image).
#            Micros (ztOS 0.5, branche micro-05) : le pilote doit garder
#            mic_mode = MIC_SIM (simulation) par défaut, 0444 ; zboot.micro,
#            zboot.codec et mic_mode interdits dans la ligne de commande de
#            l'image (les modes se posent sur le téléphone, /etc/ztos/micro.*
#            et codec.*, docs/procedures/procedure-micro.md).
#
# Nom et numéro du noyau (ztOS 0.4, 2026-11-24, décision de x13alx) : TOUS les
# profils portent LOCALVERSION=$ZTOS_KSUFFIX (scripts/version.sh, depuis le
# fichier VERSION : « -ztos0.4-beyond1lte »), jamais « b1 » ni « -wlan ».
# KBUILD_BUILD_USER=x13alx, KBUILD_BUILD_HOST=ztos ; le numéro #N
# (KBUILD_BUILD_VERSION) vient d'un compteur HORS du dépôt, augmenté de 1 à
# chaque construction. Depuis le 2026-12-12 (décision de x13alx), un seul
# compteur pour le BOOT et la recovery, ZTOS_COMPTEUR (~/src/ztos-numero-noyau),
# parti du plus grand des anciens compteurs WORK/kbuild-version (b1-build,
# b1-build-recovery) : jamais deux images avec le même numéro, jamais un
# numéro qui redescend (numero_construction). La version complète (« 7.1.0-ztos0.4-beyond1lte #47 ») est
# écrite dans OUT/NOM.kernel, à côté de l'image, et relue dans la bannière
# de l'image elle-même.
#
# Entrées (variables d'environnement, valeurs par défaut) :
#   WORK      ~/src/b1-build                 répertoire de travail (hors dépôt)
#   ZTOS_COMPTEUR ~/src/ztos-numero-noyau    compteur commun des numéros #N
#                                            (BOOT et recovery, hors dépôt)
#   KVER      7.3.7                          version du noyau (7.1 : l'ancienne)
#   LINUX_TAR ~/src/linux-$KVER.tar.xz       + linux-sha256sums.asc à côté
#   UNILOADER ~/src/uniLoader                clone amont, au commit e7c9d7b
#   REF       ~/src/b1-ref/boot.img          COPIE du boot.img sauvegardé
#   OUT       <dépôt>/releves/phase2b (rescue1) ou phase2d (rescue2*)
#   SWRESET   1                              1 : redémarrage par SWRESET du
#                                            PMU (nœud restart activé, marche
#                                            R5) ; 0 : désactivé, le chien de
#                                            garde réinitialise (marche R4)
#   PERIC     0                              1 : BOOT d'essai de la marche
#                                            H2a des capteurs (profil root
#                                            seulement) : pinctrl PERIC0 et
#                                            PERIC1 actifs, sans aucun
#                                            consommateur ; 0 : désactivés
#   HUB       0                             1 : BOOT d'essai du hub (marche
#                                            H2b, profil root, avec PERIC=1) :
#                                            SPI17 et le hub dans le DT, les
#                                            modules du hub ; exige HUB_SPI_HZ
#   HUB_SPI_HZ (aucune)                      horloge de l'USI16, en Hz, LUE à
#                                            la marche H2a (USI16_IPCLK_HZ=,
#                                            jamais devinée) ; avec HUB=1
#   FLASH     0                              1 : BOOT d'essai du flash (K2,
#                                            K3 ; profil root, avec PERIC=1) :
#                                            bus hsi2c@10920000 et S2MPB02 dans
#                                            le DT ; exige FLASH_I2C_HZ
#   FLASH_I2C_HZ (aucune)                    horloge de l'USI10, en Hz, LUE à
#                                            la marche H2a (USI10_IPCLK_HZ=) ;
#                                            avec FLASH=1
#   CAM       0                              1 : BOOT d'essai de la caméra
#                                            avant (marche K4, profil root,
#                                            avec PERIC=1 et le nœud du
#                                            S2MPB02 de capteurs-05) : nœud
#                                            et bus I2C_CAM2 dans le DT,
#                                            cam-avant-b1lte en module ; exige
#                                            CAM_I2C_HZ et SOCLE_CIS_CLK1
#   CAM_I2C_HZ (aucune)                      horloge de I2C_CAM2, en Hz, LUE
#                                            par camera.sh (I2C_CAM2_IPCLK_HZ=,
#                                            jamais devinée) ; avec CAM=1
#   SOCLE_CIS_CLK1 (aucune)                  sortie CIS_CLK1 du socle (MCLK de
#                                            la caméra avant, « &étiquette
#                                            INDEX », 06-camera.md 3.1) ; avec
#                                            CAM=1
#   CAM06     0                              1 : BOOT d'essai de l'ultra
#                                            grand-angle (0.6, ligne 12,
#                                            profil root, avec PERIC=1 et
#                                            FLASH=1) : rails du S2MPB02,
#                                            bus I2C_CAM1 et S5K3P9 dans le
#                                            DT, zcam-s5k-b1lte en module et
#                                            ses tables ; exige CAM_I2C1_HZ
#                                            et SOCLE_CIS_CLK3
#   CAM_I2C1_HZ (aucune)                     horloge de hsi2c@10870000, en Hz,
#                                            LUE par la partie « cam » de la
#                                            séance 052g (CAM_I2C1_HZ=,
#                                            jamais devinée) ; avec CAM06=1
#   SOCLE_CIS_CLK3 (aucune)                  sortie CIS_CLK3 du socle
#                                            (« &étiquette INDEX »,
#                                            06-camera.md 3.1) ; avec CAM06=1
#   SAM       ~/src/samsung-ref/k9820        dépôt du noyau de Samsung
#                                            (a412cfa) : setA.h du S5K3P9,
#                                            lu par mk-s5k-tables.py ; avec
#                                            CAM06=1
#   BT        0                              1 : Bluetooth tenu par le noyau
#                                            (0.5.2 ; profils root et
#                                            sysdata, avec PERIC=1) : USI,
#                                            UART_BT, nœud bluetooth et
#                                            contrôleur CMGP dans le DT ;
#                                            bluetooth, btbcm, hci_uart en
#                                            modules ; exige BT_UART_HZ
#   BT_UART_HZ (aucune)                      fréquence de l'horloge de UART_BT,
#                                            en Hz, LUE à la marche B1 (jamais
#                                            devinée) ; avec BT=1 seulement
#   BT_MAX_SPEED 3000000                     vitesse du lien (max-speed) ;
#                                            115200 : repli sans changement
#                                            de vitesse ; avec BT=1 seulement
#   ESSAI051  0                              1 : BOOT d'essai unique de la 0.5.1
#                                            (docs/seances/boot-unique-051.md, lancé par
#                                            build-essai-051.sh) : toutes les
#                                            options d'essai, zboot.essai=051 ;
#                                            ni VEILLE ni AFC
#   RTC       0                              1 : BOOT d'essai de la RTC du
#                                            PMIC, voie B (profil root
#                                            seulement) : nœud rtc@203c000 et
#                                            état de broche zrtc-irq (gpa0-1)
#                                            dans le DT, zrtc-b1lte en module
#                                            d'essai (mode=dry par défaut)
#   VEILLE    (aucune)                       essai : BOOT d'essai de la veille
#                                            (marches V2 et V3, profil root
#                                            seulement, NOM en « -veille ») :
#                                            zboot.veille=essai, le crochet
#                                            zveille-b1lte écrit vraiment
#                                            (chien de garde du SoC). Sans
#                                            VEILLE, zboot.veille est refusé.
#   AFC       (aucune)                       essai : BOOT d'essai de la charge
#                                            rapide (marches A2 à A4, profil
#                                            root seulement, NOM en « -afc »,
#                                            jamais avec VEILLE) :
#                                            zboot.chg=afc. Sans AFC,
#                                            zboot.chg=afc est refusé.
#   MAX77705  0                              1 : la MAX77705 tenue par le noyau,
#                                            marche 2 de la 0.5.2 (profil root
#                                            seulement) : cœur 0x66 et jauge
#                                            0x36 dans le DT
#                                            (exynos9820-beyond1lte-max77705.dtsi),
#                                            ni chargeur, ni prise, ni vibreur ;
#                                            0 (défaut) : aucun nœud, nos
#                                            scripts parlent seuls à la puce
#   VIBREUR   0                              1 : le vibreur de la MAX77705,
#                                            marche 3 de la 0.5.2 (exige
#                                            MAX77705=1 et PERIC=1, profil root
#                                            seulement) : PWM n°1, gpg1-7,
#                                            gpp3-1 et nœud haptic du cœur
#                                            (exynos9820-beyond1lte-vibreur.dtsi) ;
#                                            pwm-samsung, ff-memless et
#                                            max77693-haptic en modules, que
#                                            seul zvib-b1lte charge (coupure
#                                            au démarrage : vibreur.off) ;
#                                            0 (défaut) : rien du vibreur
#   MODEM     0                              1 : le module du modem
#                                            (zrn-modem-b1lte.ko, construit par
#                                            build-modem-b1lte.sh contre CE
#                                            noyau, sim=1 par défaut) dans
#                                            OUT/NOM.modules, pour zmodemd de
#                                            l'image (0.5.2, décision de x13alx du
#                                            2026-12-12 ; profil root ou
#                                            sysdata seulement). Rien dans
#                                            l'initramfs ; jamais chargé
#                                            d'office (controle_modem)
#   TMU       0                              1 : notre pilote du TMU du 9820,
#                                            lecture seule, intégré, et les
#                                            cinq zones du SoC de l'arbre
#                                            d'origine (critique 115 °C)
#                                            (exynos9820-beyond1lte-tmu.dtsi ;
#                                            lot « BOOT de sécurité » du
#                                            2026-12-13 ; profil root ou
#                                            sysdata seulement) ; 0 (défaut,
#                                            et le BOOT de secours) : rien.
#                                            Avec MAX77705=1, la zone de la
#                                            batterie (critique 60 °C) vient
#                                            du dtsi de la MAX77705
#   REPOS     0                          1 : BOOT d'essai des états de repos
#                                            (C2, branche repos-051,
#                                            docs/etudes/etude-repos.md section 5 ;
#                                            profil root seulement) : le module
#                                            zrepos-b1lte (dry=1 et cpus=0x04
#                                            par défaut) dans OUT/NOM.essai ;
#                                            ni DT, ni option du noyau changés
#
# RTC du PMIC, voie B (ztOS 0.5.1, branche rtc-051, docs/etudes/etude-rtc.md 6.2 et
# 10, docs/procedures/procedure-rtc-b.md) : RTC=1 inclut exynos9820-beyond1lte-rtc.dtsi ;
# aucune option du noyau à ajouter (RTC_CLASS, RTC_INTF_DEV et PM_SLEEP sont
# déjà là). zrtc-b1lte.ko sort dans OUT/NOM.essai (rtc.sh) et, depuis le
# 2026-12-07, dans OUT/NOM.modules (image : zrtc-b1lte.service, liste noire
# contre udev) ; jamais dans l'initramfs. mode=dry par défaut.
#
# Hub et flash (ztOS 0.5, branche capteurs-05, docs/etudes/capteurs-hub.md,
# docs/procedures/flash-b1lte.md) : HUB=1 inclut exynos9820-beyond1lte-hub.dtsi après
# « #define HUB_SPI_HZ » (SPI et SPI_S3C64XX sont déjà intégrés). FLASH=1 inclut exynos9820-beyond1lte-flash.dtsi après
# « #define FLASH_I2C_HZ » ; aucune option du noyau à ajouter. Les modules
# d'essai (le cœur IIO et bcm4775-shub ; s2mpb02-flash-b1lte) sortent dans
# OUT/NOM.essai, jamais dans l'initramfs ni dans OUT/NOM.modules (que l'image
# installe et qu'udev chargerait) : chargés à la main, dry=1 par défaut. Sans
# HUB=1 ni FLASH=1 : dtsi non inclus (le défaut).
#
# Caméra avant (ztOS 0.5, branche camera-05, docs/procedures/procedure-camera.md
# section 4) : CAM=1 (profil root seulement, avec PERIC=1) inclut
# exynos9820-beyond1lte-cam.dtsi après « #define CAM_I2C_HZ » (nœud
# /camera-avant, deux états de broches de gpc1-5 ; bus hsi2c@10880000,
# I2C_CAM2, et deux états de broches de gpc0-4/5, branche camera-051) ; refus si aucun
# fichier inclus ne définit le nœud du S2MPB02
# (étiquette s2mpb02, /soc@0/i2c@10920000/pmic@59, BOOT FLASH=1 de
# capteurs-05). Les modules (mc, v4l2-dv-timings, videodev, v4l2-async,
# v4l2-fwnode et cam-avant-b1lte, dry=1 par défaut) sortent dans
# OUT/NOM.modules, chargés à la main seulement. Le DTB est relu
# (controle_dtb_cam). Sans CAM=1 : dtsi non inclus (le défaut).
# ztOS 0.6 (ligne 12, branche 06-camera) : la MCLK de la caméra avant est
# CIS_CLK1 du fournisseur d'horloges du socle (« #define SOCLE_CIS_CLK1 »,
# obligatoire ; le nœud /camera-avant n'a plus de registre) ; les
# alimentations de la caméra avant sont des régulateurs du pilote du
# S2MPB02 ; CAM=1 inclut aussi
# exynos9820-beyond1lte-cam-alims.dtsi (BUCK2, partagé) et
# -cam-avant-alims.dtsi (LDO16, LDO13, LDO6, LDO5).
#
# Ultra grand-angle (ztOS 0.6, ligne 12, docs/versions/06-camera.md) :
# CAM06=1 (profil root, avec PERIC=1 et FLASH=1) inclut
# exynos9820-beyond1lte-cam-alims.dtsi (BUCK2, LDO15, LDO4, LDO8) et
# -cam-ugA.dtsi après « #define CAM_I2C1_HZ » et « #define SOCLE_CIS_CLK3 »
# (bus hsi2c@10870000, S5K3P9 à 0x2d ; le nœud du récepteur CSIS1 reste
# « disabled » : CAM06_CSIS n'est pas posé ici, il attend le socle). Les
# modules (le cœur V4L2 et zcam-s5k-b1lte, dry=1 par défaut) sortent dans
# OUT/NOM.modules ; les tables du S5K3P9 sont faites ici par
# scripts/mk-s5k-tables.py depuis setA.h de SAM (empreinte épinglée), jamais
# prises dans Git, et sortent dans OUT/NOM.modules/firmware/ztos/. Le DTB est
# relu (controle_dtb_cam06, et controle_dtb_rails : sous le S2MPB02, les
# seuls rails attendus). Sans CAM06=1 : rien de l'ultra grand-angle.
#
# IIO et V4L2 (ztOS 0.5, décision de x13alx à l'intégration du lot) : dans la
# configuration de tous les jours du profil root, en modules, avec ou sans
# option d'essai, pour que les BOOT d'essai se construisent ensuite en
# incrémental. IIO, IIO_TRIGGERED_BUFFER et IIO_KFIFO_BUF ; refus si une
# option hors IIO change. MEDIA_SUPPORT, VIDEO_DEV, V4L2_ASYNC, V4L2_FWNODE,
# sans aucun pilote de capteur, d'USB, de PCI, de TV ni de radio ; refus si
# une option intégrée (=y) hors MEDIA_, VIDEO_, V4L2_ change. Rien ne les
# charge : ni l'initramfs, ni OUT/NOM.modules hors des options, ni aucun nœud
# du DT sans les options (leurs dtsi refusés sans elles). Absents des autres
# profils.
#
# Bluetooth (ztOS 0.5.2, branche 052-bluetooth, docs/versions/052-bluetooth.md) :
# BT=1 (profils root et sysdata, avec PERIC=1) inclut
# exynos9820-beyond1lte-bt.dtsi, après « #define BT_UART_HZ » et « #define
# BT_MAX_SPEED ». À CHAQUE démarrage de ce BOOT, par les pilotes intégrés :
# l'USI de UART_BT (SW_CONF, USI_CON, USI_OPTION), les broches gpq0-0..3 du
# port, le port lui-même (masque de ses interruptions), et la sonde du
# contrôleur CMGP (lectures seulement ; une ligne du GIC par banc). La puce,
# elle, n'est allumée que par hci_bcm, quand zbt-b1lte charge hci_uart (mode
# réel). BT, BT_HCIUART et BT_BCM en modules, BT_HCIUART_BCM ; refus si une
# option intégrée (=y) hors BT_ change ; 0.5.3 (BOOT #112) : RFCOMM, son tty,
# BNEP et uinput en plus, pour bluetoothd. Les modules (avec ecdh_generic, ecc,
# kpp) sortent dans OUT/NOM.modules ; seul zbt-b1lte les charge. Sans BT=1 :
# CONFIG_BT absent, dtsi non inclus, CMGP désactivé (le défaut).
#
# Pinctrl PERIC0/PERIC1 (2026-12-04, marche H2a de docs/etudes/etude-capteurs-2.md,
# docs/procedures/procedure-capteurs.md) : la table du 9820 est dans le noyau de tous les
# profils (patch-pinctrl-exynos9820.py), les deux nœuds restent « disabled »
# dans exynos9820.dtsi. PERIC=1 (profil root seulement) inclut
# exynos9820-beyond1lte-peric.dtsi, qui les active ; le pilote les sonde sans
# écrire aucun registre. Le DTB est relu (controle_dtb_peric) : aucun
# consommateur (ni phandle, ni état pinctrl, ni horloge), aucun nœud SPI17.
#
# Redémarrage (2026-12-03, point 59, docs/etudes/etude-redemarrage.md), tous les
# profils : nœud reboot-mode dans le DT (INFORM3 : sans argument → système,
# recovery, download) ; nœud restart (SWRESET) désactivé dans le DTS,
# activé par exynos9820-beyond1lte-swreset.dtsi avec SWRESET=1, PAR DÉFAUT
# depuis la 0.4.4 (décision de x13alx du 2026-12-04, après R5 conforme sur la
# 0.4.3, BOOT #63) ; SWRESET=0 : retour à la voie du chien de garde (R4).
# Options et DTB contrôlés
# (controle_config_redemarrage, controle_dtb_redemarrage). Le retour de
# secours d'uniLoader (INFORM3 = recovery) ne change pas.
#
# Rien n'est flashé, rien n'est envoyé au téléphone.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=version.sh
. "$ROOT/scripts/version.sh"
B1LTE=$ROOT/kernel/beyond1lte
WORK=${WORK:-$HOME/src/b1-build}
KVER=${KVER:-7.3.7}
LINUX_TAR=${LINUX_TAR:-$HOME/src/linux-$KVER.tar.xz}
# correctifs panfrost de la série du noyau (2026-12-02, docs/materiel/noyau-7.3.md)
case $KVER in
7.1|7.1.*) PANFROST=$B1LTE/panfrost ;;
7.3|7.3.*) PANFROST=$B1LTE/panfrost/7.3 ;;
*) echo "KVER=$KVER : aucune série de correctifs panfrost (7.1 ou 7.3)" >&2; exit 1 ;;
esac
UNILOADER=${UNILOADER:-$HOME/src/uniLoader}
UNILOADER_COMMIT=e7c9d7ba1bd0d13e4ecf3f962786e10d7d9d0271
REF=${REF:-$HOME/src/b1-ref/boot.img}
BOOT_PART_SIZE=57671680		# partition BOOT du S10 (relevé phase 0b)
INFORM3=0x12345674		# retour de secours : RECOVERY
NAME=${1:?nom de l\'image}
PROFILE=${2:-rescue1}
# Fonctions rejouées telles quelles par scripts/test-version-b1lte.sh (extraites
# entre les deux marques).
# >>> version-noyau
# profil_options PROFIL : les options du profil ; code 2 si inconnu, 1 si
# ROOTP, WLAN, GPU et SON ne vont pas ensemble (le Wi-Fi, le GPU et le son sont
# dans root, et là seulement)
profil_options() {
	MEM= SMP= KEYS= TOUCH= DECON= ZCHG= ACPM= UFS= ZTOUCH= ZSUPER= ROOTP= VERROU= ZFLASH= ZREC= ZDATA= WLAN= GPU= SON= SYSDATA=
	case "$1" in
	rescue1) ;;
	rescue2a) MEM=1 ZCHG=1 ;;
	rescue2b) MEM=1 ZCHG=1 SMP=1 ;;
	rescue2c) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 ;;
	acpmread) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 ACPM=read ;;
	acpmon) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 ACPM=on ;;
	touchboot) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 ACPM=on ZTOUCH=1 ;;
	ufsro) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 UFS=1 ;;
	superro) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 UFS=1 ZSUPER=1 ;;
	root) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 UFS=1 ACPM=on ZTOUCH=1 ROOTP=1 WLAN=1 GPU=1 SON=1 ;;
	# sysdata (2026-12-12) : root, plus la racine en forme B (SYSDATA)
	sysdata) profil_options root || return 1; SYSDATA=1; return 0 ;;
	verrouram) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 VERROU=1 ;;
	flashram) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 ZFLASH=1 ;;
	flash) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 UFS=1 ZFLASH=1 ;;
	recoveryram) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 ACPM=on ZTOUCH=1 ZREC=1 ;;
	# recovery (2026-12-12) : recoveryram, plus l'UFS, zflash et zdata
	recovery) MEM=1 ZCHG=1 SMP=1 KEYS=1 TOUCH=1 DECON=1 ACPM=on ZTOUCH=1 ZREC=1 UFS=1 ZFLASH=1 ZDATA=1 ;;
	*) return 2 ;;
	esac
	case "$1:$ROOTP:$WLAN:$GPU:$SON" in root:1:1:1:1|*::::) ;; *) return 1 ;; esac
}
# numero_construction COMMUN ANCIEN [COMPTEUR…] : le numéro #N de cette
# construction, affiché.
# Un seul compteur pour le BOOT et la recovery (décision de x13alx du
# 2026-12-12) : COMMUN (ZTOS_COMPTEUR, hors du dépôt et hors de tout arbre de
# travail). Les COMPTEUR sont les anciens compteurs des arbres de travail
# (WORK/kbuild-version de b1-build, de b1-build-recovery…). Le numéro
# précédent est le PLUS GRAND de COMMUN et des COMPTEUR qui existent : rien
# ne redescend, même si l'un d'eux est en retard. ANCIEN (le .version du
# noyau) n'est lu que si aucun d'eux n'existe (première construction).
# N = ce plus grand + 1, écrit dans COMMUN, puis dans chaque COMPTEUR qui
# existe et dans le premier (créé) : un ancien script qui lirait encore le
# compteur de son arbre partirait au-dessus de N. Refuse tout compteur
# illisible, sans rien écrire. Verrou (flock) sur COMMUN.verrou : deux
# constructions en même temps n'ont pas le même numéro.
numero_construction() {
	local commun=$1 a=${2:-} n=0 v f vu=
	shift 2 || shift $#
	(
		if command -v flock >/dev/null; then flock -x 9 || exit 1; fi
		for f in "$commun" "$@"; do
			[ -f "$f" ] || continue
			v=$(cat -- "$f")
			[[ $v =~ ^[0-9]{1,6}$ ]] || { echo "compteur $f illisible : « ${v:0:20} »" >&2; exit 1; }
			vu=1
			[ $((10#$v)) -gt "$n" ] && n=$((10#$v))
		done
		if [ -z "$vu" ] && [ -n "$a" ] && [ -f "$a" ]; then
			v=$(cat -- "$a")
			[[ $v =~ ^[0-9]{1,6}$ ]] || { echo "compteur $a illisible : « ${v:0:20} »" >&2; exit 1; }
			n=$((10#$v))
		fi
		n=$((n + 1))
		echo "$n" > "$commun.tmp" && mv -f -- "$commun.tmp" "$commun" || exit 1
		for f in "$@"; do
			[ -f "$f" ] || [ "$f" = "${1:-}" ] || continue
			echo "$n" > "$f.tmp" && mv -f -- "$f.tmp" "$f" || exit 1
		done
		echo "$n"
	) 9>>"$commun.verrou"
}
# option_gpu PROFIL [ARG] (ztOS 0.4.1, décision de x13alx, 2026-11-26) : le
# troisième argument, facultatif. Seul « zboot.gpu=off » est permis, et dans
# le profil root seulement (une image de secours sans GPU : zgpu-b1lte ne
# charge rien, même avec /etc/ztos/gpu.on). Écrit GPUOFF (vide, ou
# « zboot.gpu=off »). « zboot.gpu=on » et « zboot.gpu=read » restent refusés :
# le mode se choisit dans l'image (gpu.on) ou sur le téléphone.
option_gpu() {
	GPUOFF=
	case ${2-} in
	'') return 0 ;;
	zboot.gpu=off)
		[ "$1" = root ] || { echo "zboot.gpu=off : profil root seulement (les autres n'ont pas de GPU)" >&2; return 1; }
		GPUOFF=zboot.gpu=off ;;
	*) echo "argument refusé : « ${2:0:40} » (seul zboot.gpu=off est permis, profil root)" >&2; return 1 ;;
	esac
}
# controle_gpu_cmdline LIGNE : aucun zboot.gpu, ou exactement un
# « zboot.gpu=off » ; code 1 sinon (on, read, autre valeur, ou en double)
controle_gpu_cmdline() {
	local g
	g=$(tr ' ' '\n' <<<"$1" | grep -E '^zboot\.gpu=' | tr '\n' ' ')
	case "$g" in '' | 'zboot.gpu=off ') return 0 ;; esac
	echo "ligne de commande : « ${g% } » refusé (seul zboot.gpu=off est permis, une fois)" >&2
	return 1
}
# option_decon PROFIL [ARG] (2026-12-03, docs/etudes/etude-cadence.md section 7) :
# seul « zboot.decon=off » est permis, profil root seulement (BOOT de secours :
# /bin/zdecon ne charge rien, l'écran reste à simpledrm). Écrit DECONOFF (vide,
# ou « zboot.decon=off »). Sans lui, bx-decon pilote l'écran : aucune valeur
# « on » n'existe.
option_decon() {
	DECONOFF=
	case ${2-} in
	'') return 0 ;;
	zboot.decon=off)
		[ "$1" = root ] || { echo "zboot.decon=off : profil root seulement (seul root a /bin/zdecon)" >&2; return 1; }
		DECONOFF=zboot.decon=off ;;
	*) echo "argument refusé : « ${2:0:40} » (seul zboot.decon=off est permis, profil root)" >&2; return 1 ;;
	esac
}
# controle_decon_cmdline LIGNE : aucun zboot.decon, ou exactement un
# « zboot.decon=off » ; code 1 sinon
controle_decon_cmdline() {
	local g
	g=$(tr ' ' '\n' <<<"$1" | grep -E '^zboot\.decon=' | tr '\n' ' ')
	case "$g" in '' | 'zboot.decon=off ') return 0 ;; esac
	echo "ligne de commande : « ${g% } » refusé (seul zboot.decon=off est permis, une fois)" >&2
	return 1
}
# options_supp [ARG...] (ztOS 0.4.1, décision de x13alx, 2026-11-26) : les
# arguments facultatifs après le profil, trois au plus (deux avant le
# 2026-12-03), dans n'importe quel ordre, reconnus à leur forme : dry, man ou
# reel → CHGARG (voir choix_chg) ; zboot.gpu=off → GPUARG (voir option_gpu) ;
# zboot.decon=off → DECONARG (voir option_decon). Un argument vide est ignoré.
# Code 1 sur un doublon, une valeur inconnue ou plus de trois arguments. Les
# règles par profil restent dans choix_chg, option_gpu et option_decon.
options_supp() {
	local a
	CHGARG= GPUARG= DECONARG=
	[ $# -le 3 ] || { echo "trop d'arguments : <nom> [profil] [dry|man|reel] [zboot.gpu=off] [zboot.decon=off]" >&2; return 1; }
	for a in "$@"; do
		case $a in
		'') ;;
		dry|man|reel)
			[ -z "$CHGARG" ] || { echo "mode de charge en double : $CHGARG et $a" >&2; return 1; }
			CHGARG=$a ;;
		zboot.gpu=off)
			[ -z "$GPUARG" ] || { echo "zboot.gpu=off en double" >&2; return 1; }
			GPUARG=$a ;;
		zboot.decon=off)
			[ -z "$DECONARG" ] || { echo "zboot.decon=off en double" >&2; return 1; }
			DECONARG=$a ;;
		*) echo "argument refusé : « ${a:0:40} » (dry, man, reel, zboot.gpu=off ou zboot.decon=off)" >&2; return 1 ;;
		esac
	done
}
# <<< version-noyau
# Fonction rejouée telle quelle par scripts/test-chg-man-b1lte.sh.
# >>> choix-chg
# choix_chg PROFIL ZCHG [MODE] : affiche la valeur de zboot.chg. Sans zchg
# (ZCHG vide) : off, et aucun MODE accepté. Avec zchg : profil root, reel par
# défaut (charge réelle d'office, ztOS 0.4.5, décision de x13alx du 2026-12-04),
# dry (BOOT de secours) ou man (essai à la main, 0.4.1) ; autres profils : dry
# seulement, par défaut. on toujours refusé. Code 1 et message sur la sortie
# d'erreur sinon.
choix_chg() {
	local p=$1 z=$2 m=${3:-}
	if [ -z "$z" ]; then
		[ -z "$m" ] || { echo "$p : pas de zchg, zboot.chg=$m refusé" >&2; return 1; }
		echo off; return 0
	fi
	case "$m" in
	'') if [ "$p" = root ]; then echo reel; else echo dry; fi ;;
	dry) echo dry ;;
	man|reel) [ "$p" = root ] || { echo "zboot.chg=$m réservé au profil root (pas $p)" >&2; return 1; }
		echo "$m" ;;
	on) echo "zboot.chg=on interdit" >&2; return 1 ;;
	afc) echo "zboot.chg=afc interdit (charge rapide : simulation seulement, 0.5)" >&2; return 1 ;;
	*) echo "mode de charge inconnu : $m (dry, man ou reel)" >&2; return 1 ;;
	esac
}
# <<< choix-chg
# Fonction rejouée telle quelle par scripts/test-panfrost-b1lte.sh.
# >>> panfrost
# corrige_panfrost SRC DOSSIER TRAVAIL : les correctifs DOSSIER/0*.patch
# (kernel/beyond1lte/panfrost) appliqués à l'arbre SRC, dans l'ordre, UNE
# fois : d'abord tous sur une copie de drivers/gpu/drm/panfrost (dans
# TRAVAIL/panfrost-essai, patch sans approximation : --fuzz=0), puis sur
# l'arbre. La marque SRC/.ztos-panfrost (empreinte de la série) dit qu'ils y
# sont ; marque d'une autre série, ou panfrost déjà touché sans marque :
# refus (sources à réextraire).
corrige_panfrost() {
	local src=$1 d=$2 w=$3 e p
	local m=$src/.ztos-panfrost
	e=$(cat "$d"/0*.patch | sha256sum | cut -d' ' -f1)
	if [ -f "$m" ]; then
		[ "$(cat "$m")" = "$e" ] && return 0
		echo "panfrost : $src porte une autre série de correctifs ($m) ; réextraire les sources" >&2
		return 1
	fi
	if grep -q 'exynos9820' "$src/drivers/gpu/drm/panfrost/panfrost_drv.c"; then
		echo "panfrost : $src déjà modifié, sans marque ; réextraire les sources" >&2
		return 1
	fi
	rm -rf "${w:?}/panfrost-essai"
	mkdir -p "$w/panfrost-essai/drivers/gpu/drm"
	cp -r "$src/drivers/gpu/drm/panfrost" "$w/panfrost-essai/drivers/gpu/drm/"
	for p in "$d"/0*.patch; do
		patch -p1 -d "$w/panfrost-essai" --forward --fuzz=0 -s < "$p" ||
			{ echo "panfrost : ${p##*/} ne s'applique pas à $src" >&2; return 1; }
	done
	for p in "$d"/0*.patch; do
		patch -p1 -d "$src" --forward --fuzz=0 -s < "$p" ||
			{ echo "panfrost : ${p##*/} refusé par $src après l'essai" >&2; return 1; }
	done
	echo "$e" > "$m"
}
# <<< panfrost
# Fonctions rejouées telles quelles par scripts/test-redemarrage-b1lte.sh.
# >>> redemarrage
# choix_swreset VALEUR : affiche 1 (vide ou 1 : SWRESET du PMU, par défaut
# depuis la 0.4.4) ou 0 (nœud restart désactivé, le chien de garde
# réinitialise) ; code 1 sinon.
choix_swreset() {
	case ${1:-1} in
	0) echo 0 ;;
	1) echo 1 ;;
	*) echo "SWRESET=${1:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# controle_config_redemarrage CONFIG : les pilotes du redémarrage et de
# l'extinction intégrés (=y) : syscon-reboot, syscon-poweroff,
# syscon-reboot-mode (et reboot-mode), syscon ; sysrq (deadman, zthermal).
controle_config_redemarrage() {
	local s
	for s in POWER_RESET=y POWER_RESET_SYSCON=y POWER_RESET_SYSCON_POWEROFF=y SYSCON_REBOOT_MODE=y \
		REBOOT_MODE=y MFD_SYSCON=y MAGIC_SYSRQ=y; do
		grep -qx "CONFIG_$s" "$1" || { echo "redémarrage : CONFIG_$s absent" >&2; return 1; }
	done
}
# controle_dtb_redemarrage DTB SW : relit le DTB construit (fdtget, dtc).
# PMU (/soc@0/system-controller@15860000) en syscon + simple-mfd ; son enfant
# reboot-mode : offset 0x80c (INFORM3), exactement mode-normal et mode-system
# 0x12345670, mode-recovery 0x12345674, mode-download 0x12345671 (valeurs de
# sec_reboot.c), sans mask ; /restart : regmap vers le PMU, offset 0x3a00,
# mask et value 0x2 (SWRESET_TRIGGER, exynos-reboot.c), sans priorité,
# désactivé si SW=0, actif si SW=1 ; /poweroff inchangé (PS_HOLD 0x30c, bit
# 8 à 0) ; un seul nœud de chaque sorte dans tout l'arbre.
controle_dtb_redemarrage() {
	local b=$1 sw=$2 p=/soc@0/system-controller@15860000 m n v s
	m=$p/reboot-mode
	command -v fdtget >/dev/null && command -v "${DTC:-dtc}" >/dev/null ||
		{ echo "redémarrage : fdtget ou dtc introuvable (paquet device-tree-compiler)" >&2; return 1; }
	[ "$(fdtget -t s "$b" $p compatible 2>/dev/null)" = "samsung,exynos9820-pmu syscon simple-mfd" ] ||
		{ echo "redémarrage : PMU sans syscon ni simple-mfd" >&2; return 1; }
	[ "$(fdtget -t s "$b" $m compatible 2>/dev/null)" = syscon-reboot-mode ] &&
		[ "$(fdtget -t x "$b" $m offset 2>/dev/null)" = 80c ] ||
		{ echo "redémarrage : reboot-mode absent, ou pas sur INFORM3 (0x80c)" >&2; return 1; }
	[ "$(fdtget -p "$b" $m 2>/dev/null | sort | tr '\n' ' ')" = "compatible mode-download mode-normal mode-recovery mode-system offset " ] ||
		{ echo "redémarrage : propriétés de reboot-mode inattendues" >&2; return 1; }
	for n in normal:12345670 system:12345670 recovery:12345674 download:12345671; do
		v=$(fdtget -t x "$b" $m "mode-${n%%:*}" 2>/dev/null) || v=
		[ "$v" = "${n#*:}" ] || { echo "redémarrage : mode-${n%%:*} = « $v », attendu 0x${n#*:}" >&2; return 1; }
	done
	[ "$(fdtget -t s "$b" /restart compatible 2>/dev/null)" = syscon-reboot ] &&
		[ "$(fdtget -t x "$b" /restart regmap 2>/dev/null)" = "$(fdtget -t x "$b" $p phandle 2>/dev/null)" ] &&
		[ "$(fdtget -t x "$b" /restart offset 2>/dev/null)" = 3a00 ] &&
		[ "$(fdtget -t x "$b" /restart mask 2>/dev/null)" = 2 ] &&
		[ "$(fdtget -t x "$b" /restart value 2>/dev/null)" = 2 ] &&
		! fdtget "$b" /restart priority >/dev/null 2>&1 ||
		{ echo "redémarrage : /restart absent, ou autre chose que SWRESET (0x3a00, bit 1) du PMU" >&2; return 1; }
	s=$(fdtget -t s "$b" /restart status 2>/dev/null) || s=okay
	case $sw:$s in
	0:disabled|1:okay) ;;
	*) echo "redémarrage : /restart « $s » avec SWRESET=$sw" >&2; return 1 ;;
	esac
	[ "$(fdtget -t s "$b" /poweroff compatible 2>/dev/null)" = syscon-poweroff ] &&
		[ "$(fdtget -t x "$b" /poweroff offset 2>/dev/null)" = 30c ] &&
		[ "$(fdtget -t x "$b" /poweroff mask 2>/dev/null)" = 100 ] &&
		[ "$(fdtget -t x "$b" /poweroff value 2>/dev/null)" = 0 ] ||
		{ echo "redémarrage : /poweroff modifié" >&2; return 1; }
	v=$("${DTC:-dtc}" -q -I dtb -O dts "$b" 2>/dev/null) || { echo "redémarrage : DTB illisible" >&2; return 1; }
	for n in syscon-reboot syscon-reboot-mode syscon-poweroff; do
		[ "$(grep -c "compatible = \"$n\";" <<<"$v")" = 1 ] ||
			{ echo "redémarrage : $n présent plus d'une fois, ou absent" >&2; return 1; }
	done
}
# controle_scripts_redemarrage FICHIER... : aucune ligne utile (hors
# commentaires) n'appelle reboot. Dans l'initramfs, un redémarrage sur
# erreur passe par sysrq-b (sans notificateur : INFORM3 reste à la recovery
# d'uniLoader) ; busybox reboot n'a pas d'argument et irait au système.
controle_scripts_redemarrage() {
	local f code
	for f; do
		[ -f "$f" ] || { echo "redémarrage : $f introuvable" >&2; return 1; }
		code=$(grep -v '^[[:space:]]*#' "$f") || continue
		if grep -qE '(^|[^[:alnum:]_.=/-])reboot([^[:alnum:]_.-]|$)' <<<"$code"; then
			echo "redémarrage : $f appelle reboot (sysrq-b pour une erreur)" >&2
			return 1
		fi
	done
}
# <<< redemarrage
# Fonctions rejouées telles quelles par scripts/test-pinctrl-exynos9820.sh.
# >>> peric
# choix_peric VALEUR PROFIL : affiche 0 (vide ou 0 : PERIC0 et PERIC1
# désactivés, le BOOT de tous les jours) ou 1 (BOOT d'essai de la marche H2a,
# profil root seulement) ; code 1 sinon.
choix_peric() {
	local p=${2-}
	case ${1:-0}:$p in
	0:*) echo 0 ;;
	1:root) echo 1 ;;
	1:*) echo "PERIC=1 : profil root seulement (BOOT d'essai de H2a), pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "PERIC=${1:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# controle_dtb_peric DTB PE : relit le DTB construit (fdtget). PERIC0
# (/soc@0/pinctrl@10430000, SPI 380) et PERIC1 (/soc@0/pinctrl@10830000,
# SPI 407) : samsung,exynos9820-pinctrl, « disabled » si PE=0, « okay » si
# PE=1 ; dans les deux cas, exactement compatible, interrupts, reg et status
# (ni horloge, ni pinctrl-names, ni pinctrl-0) ; pour enfants, leurs seuls
# bancs, dans l'ordre de la table, chacun avec exactement #gpio-cells,
# #interrupt-cells, gpio-controller et interrupt-controller, sans enfant.
# Aucun phandle ni dans les nœuds ni dans les bancs : dtc n'en pose que sur
# un nœud référencé, donc aucun consommateur (ni état pinctrl, ni gpio, ni
# interruption). Alias pinctrl5 et pinctrl6 vers eux ; aucun nœud
# spi@10970000 (SPI17, marche H2b) ni sous / ni sous /soc@0.
# ztOS 0.5 : HO=1 (HUB=1) et FO=1 (FLASH=1), avec PE=1 seulement, admettent
# leurs consommateurs et eux seuls : HO, les bancs gpg0 et gpg4 avec un
# phandle (gpio du hub), spi17-bus-pins et spi17-cs-func-pins sous PERIC1,
# le nœud spi@10970000 ; FO, hsi2c24-bus-pins sous PERIC1. Leur contenu est
# relu par controle_dtb_hub et controle_dtb_flash.
# ztOS 0.5.2 (2026-12-12, integration-052, accord de x13alx) : BO=1 (BT=1), avec
# PE=1 seulement, admet le consommateur du Bluetooth sous PERIC0 et lui seul :
# l'état bt-wake-pins (gpg2-0) et un phandle sur le banc gpg2
# (device-wakeup-gpios). Contenu relu par controle_dtb_bt.
# ztOS 0.5.2 (2026-12-12, 052-max77705-m3, marche 3) : VO=1 (VIBREUR=1), avec
# PE=1 seulement, admet les consommateurs du vibreur sous PERIC0 et eux
# seuls : l'état vib-pwm-pins (gpp3-1) et un phandle sur le banc gpg1 (le
# régulateur du moteur, gpg1-7). Contenu relu par controle_dtb_vibreur.
controle_dtb_peric() {
	local b=$1 pe=$2 ho=${3:-0} fo=${4:-0} bo=${5:-0} vo=${6:-0} n a c x bancs p s g ph e l
	command -v fdtget >/dev/null || { echo "peric : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	case $pe in 0) s=disabled ;; 1) s=okay ;; *) echo "peric : PE=$pe (0 ou 1)" >&2; return 1 ;; esac
	case $ho:$fo:$bo:$vo in 0:0:0:0) ;; [01]:[01]:[01]:[01]) [ "$pe" = 1 ] || { echo "peric : HO=$ho FO=$fo BO=$bo VO=$vo sans PE=1" >&2; return 1; } ;;
	*) echo "peric : HO=$ho FO=$fo BO=$bo VO=$vo (0 ou 1)" >&2; return 1 ;; esac
	for n in '10430000 380 5 gpp0 gpp1 gpp2 gpp3 gpg0 gpg1 gpg2 gpg4' \
		'10830000 407 6 gpp4 gpp5 gpp6 gpc0 gpc1 gpd0 gpg3 gph0 gph1'; do
		read -r a x c bancs <<<"$n"
		p=/soc@0/pinctrl@$a
		g= ph=
		if [ "$a" = 10430000 ]; then
			[ "$ho" = 0 ] || ph="gpg0 gpg4"
			[ "$bo" = 0 ] || { ph="$ph gpg2"; g=bt-wake-pins; }
			# VIBREUR=1 : gpg1-7 (régulateur du moteur), gpp3-1 (vib-pwm-pins)
			[ "$vo" = 0 ] || { ph="$ph gpg1"; g="$g vib-pwm-pins"; }
		else
			[ "$ho" = 0 ] || g="spi17-bus-pins spi17-cs-func-pins"
			[ "$fo" = 0 ] || g="$g hsi2c24-bus-pins"
		fi
		[ "$(fdtget -t s "$b" $p compatible 2>/dev/null)" = samsung,exynos9820-pinctrl ] &&
			[ "$(fdtget -t u "$b" $p reg 2>/dev/null)" = "$((0x$a)) 4096" ] &&
			[ "$(fdtget -t u "$b" $p interrupts 2>/dev/null)" = "0 $x 4" ] ||
			{ echo "peric : $p absent, ou autre que samsung,exynos9820-pinctrl, reg 0x$a, SPI $x" >&2; return 1; }
		[ "$(fdtget -t s "$b" $p status 2>/dev/null)" = $s ] ||
			{ echo "peric : $p n'est pas « $s » avec PERIC=$pe" >&2; return 1; }
		[ "$(fdtget -p "$b" $p 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "compatible interrupts reg status" ] ||
			{ echo "peric : $p porte autre chose que compatible, interrupts, reg, status (consommateur, horloge ou état pinctrl ?)" >&2; return 1; }
		# les bancs d'abord, dans l'ordre de la table ; puis les groupes admis,
		# dans n'importe quel ordre (celui des inclusions des dtsi)
		l=$(fdtget -l "$b" $p 2>/dev/null)
		[ "$(head -n "$(wc -w <<<"$bancs")" <<<"$l" | paste -sd' ')" = "$(printf '%s-gpio-bank\n' $bancs | paste -sd' ')" ] &&
			[ "$(tail -n "+$(( $(wc -w <<<"$bancs") + 1 ))" <<<"$l" | LC_ALL=C sort | paste -sd' ')" = "$(printf '%s\n' $g | LC_ALL=C sort | paste -sd' ' | sed 's/^ //')" ] ||
			{ echo "peric : enfants de $p autres que les bancs $bancs${g:+ et $g}" >&2; return 1; }
		for x in $bancs; do
			e="#gpio-cells #interrupt-cells gpio-controller interrupt-controller"
			case " $ph " in *" $x "*) e="$e phandle" ;; esac
			[ "$(fdtget -p "$b" $p/$x-gpio-bank 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "$e" ] &&
				[ -z "$(fdtget -l "$b" $p/$x-gpio-bank 2>/dev/null)" ] ||
				{ echo "peric : banc $x de $p modifié (phandle, donc consommateur ? ou enfant)" >&2; return 1; }
		done
		[ "$(fdtget -t s "$b" /aliases pinctrl$c 2>/dev/null)" = $p ] ||
			{ echo "peric : alias pinctrl$c autre que $p" >&2; return 1; }
	done
	[ "$ho" = 1 ] || ! fdtget -l "$b" / /soc@0 2>/dev/null | grep -q '^spi@10970000$' ||
		{ echo "peric : nœud spi@10970000 (SPI17) présent : c'est la marche H2b (HUB=1)" >&2; return 1; }
	return 0
}
# <<< peric
# Fonctions rejouées telles quelles par scripts/test-essai-capteurs-b1lte.sh.
# >>> essai-capteurs
# choix_essai NOM VALEUR PROFIL HZ PE : NOM est HUB ou FLASH. Affiche 0 (vide
# ou 0 : le BOOT de tous les jours ; HZ doit alors être vide) ou 1 (BOOT
# d'essai, profil root et PE=1 seulement, HZ obligatoire : un entier de 1 MHz
# à 400 MHz, sans signe ni zéro de tête, l'horloge de l'USI lue à la marche
# H2a) ; code 1 sinon.
choix_essai() {
	local nom=$1 v=${2:-0} p=${3-} hz=${4-} pe=${5-} z
	case $nom in HUB) z=HUB_SPI_HZ ;; FLASH) z=FLASH_I2C_HZ ;; *) echo "choix_essai : « ${nom:0:20} » inconnu" >&2; return 1 ;; esac
	case $v:$p in
	0:*) [ -z "$hz" ] || { echo "$z sans $nom=1" >&2; return 1; }; echo 0 ;;
	1:root)
		[ "$pe" = 1 ] || { echo "$nom=1 : exige PERIC=1 (pinctrl PERIC0 et PERIC1)" >&2; return 1; }
		[[ $hz =~ ^[1-9][0-9]{6,8}$ ]] && [ "$hz" -le 400000000 ] ||
			{ echo "$nom=1 : $z « ${hz:0:20} » absent ou hors de 1000000..400000000 (la valeur lue à la marche H2a)" >&2; return 1; }
		echo 1 ;;
	1:*) echo "$nom=1 : profil root seulement (BOOT d'essai), pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "$nom=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# props NŒUD : ses propriétés, triées, sur une ligne (pour les contrôles)
props() { fdtget -p "$1" "$2" 2>/dev/null | LC_ALL=C sort | paste -sd' '; }
# groupe DTB NOM BROCHES : le groupe de broches NOM sous PERIC1, tel que
# 06-live.dts le donne (fonction 2, sans tirage, force 0) ; affiche son phandle
groupe() {
	local b=$1 q=/soc@0/pinctrl@10830000/$2
	[ "$(props "$b" $q)" = "phandle samsung,pin-drv samsung,pin-function samsung,pin-pud samsung,pins" ] &&
		[ "$(fdtget -t s "$b" $q samsung,pins 2>/dev/null)" = "$3" ] &&
		[ "$(fdtget -t u "$b" $q samsung,pin-function 2>/dev/null)" = 2 ] &&
		[ "$(fdtget -t u "$b" $q samsung,pin-pud 2>/dev/null)" = 0 ] &&
		[ "$(fdtget -t u "$b" $q samsung,pin-drv 2>/dev/null)" = 0 ] ||
		{ echo "essai : groupe $2 absent ou autre que « $3 », fonction 2, tirage 0, force 0" >&2; return 1; }
	fdtget -t u "$b" $q phandle
}
# horloge DTB NOM HZ : /NOM, horloge fixe à HZ ; affiche son phandle
horloge() {
	[ "$(fdtget -t s "$1" /$2 compatible 2>/dev/null)" = fixed-clock ] &&
		[ "$(fdtget -t u "$1" /$2 clock-frequency 2>/dev/null)" = "$3" ] ||
		{ echo "essai : /$2 absent ou pas à $3 Hz" >&2; return 1; }
	fdtget -t u "$1" /$2 phandle
}
# controle_dtb_hub DTB HO HZ : relit le DTB construit (fdtget). HO=0 : ni
# spi@10970000, ni /clock-usi16-ipclk. HO=1 : /soc@0/spi@10970000 exactement
# samsung,exynos850-spi, reg 0x10970000 0x100, SPI 426 niveau haut, ses deux
# horloges sur /clock-usi16-ipclk (fixe, à HZ), spi-src-clk 0, num-cs 1, les
# deux groupes de broches de 06-live.dts, status okay, rien d'autre (ni
# cs-gpios) ; un seul enfant, sensorhub@0 : brcm,bcm4775-shub, 25 MHz, mode
# 3, les cinq gpio (pwr-en gpg0-2, mcu-req gpg4-1, mcu-resp gpg4-2, host-req
# gpa1-7, ap-sleep gpa0-5), ni pinctrl, ni vdd-supply, ni interruption.
# Jamais de nœud usi@109700c0 (il écrirait le mode de l'USI16).
controle_dtb_hub() {
	local b=$1 ho=$2 hz=$3 p=/soc@0/spi@10970000 h ck g1 g2 x
	command -v fdtget >/dev/null || { echo "hub : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	fdtget -l "$b" / /soc@0 2>/dev/null | grep -qx 'usi@109700c0' &&
		{ echo "hub : nœud usi@109700c0 présent (il écrirait SW_CONF)" >&2; return 1; }
	if [ "$ho" = 0 ]; then
		fdtget -l "$b" / /soc@0 2>/dev/null | grep -qx 'spi@10970000\|clock-usi16-ipclk' &&
			{ echo "hub : spi@10970000 ou clock-usi16-ipclk présent sans HUB=1" >&2; return 1; }
		return 0
	fi
	[ "$ho" = 1 ] || { echo "hub : HO=$ho (0 ou 1)" >&2; return 1; }
	ck=$(horloge "$b" clock-usi16-ipclk "$hz") || return 1
	g1=$(groupe "$b" spi17-bus-pins "gph0-2 gph0-1 gph0-0") || return 1
	g2=$(groupe "$b" spi17-cs-func-pins "gph0-3") || return 1
	[ "$(fdtget -t s "$b" $p compatible 2>/dev/null)" = samsung,exynos850-spi ] &&
		[ "$(fdtget -t u "$b" $p reg 2>/dev/null)" = "$((0x10970000)) 256" ] &&
		[ "$(fdtget -t u "$b" $p interrupts 2>/dev/null)" = "0 426 4" ] &&
		[ "$(fdtget -t u "$b" $p clocks 2>/dev/null)" = "$ck $ck" ] &&
		[ "$(fdtget -t s "$b" $p clock-names 2>/dev/null)" = "spi spi_busclk0" ] &&
		[ "$(fdtget -t u "$b" $p samsung,spi-src-clk 2>/dev/null)" = 0 ] &&
		[ "$(fdtget -t u "$b" $p num-cs 2>/dev/null)" = 1 ] &&
		[ "$(fdtget -t s "$b" $p pinctrl-names 2>/dev/null)" = default ] &&
		[ "$(fdtget -t u "$b" $p pinctrl-0 2>/dev/null)" = "$g1 $g2" ] &&
		[ "$(fdtget -t s "$b" $p status 2>/dev/null)" = okay ] &&
		[ "$(props "$b" $p)" = "#address-cells #size-cells clock-names clocks compatible interrupts num-cs pinctrl-0 pinctrl-names reg samsung,spi-src-clk status" ] ||
		{ echo "hub : $p absent ou différent (compatible, reg, SPI 426, horloges, broches, status, ou une propriété de plus)" >&2; return 1; }
	[ "$(fdtget -l "$b" $p 2>/dev/null | paste -sd' ')" = sensorhub@0 ] || { echo "hub : enfants de $p autres que sensorhub@0" >&2; return 1; }
	h=$p/sensorhub@0
	[ "$(fdtget -t s "$b" $h compatible 2>/dev/null)" = brcm,bcm4775-shub ] &&
		[ "$(fdtget -t u "$b" $h reg 2>/dev/null)" = 0 ] &&
		[ "$(fdtget -t u "$b" $h spi-max-frequency 2>/dev/null)" = 25000000 ] &&
		[ "$(props "$b" $h)" = "ap-sleep-gpios compatible host-req-gpios mcu-req-gpios mcu-resp-gpios pwr-en-gpios reg spi-cpha spi-cpol spi-max-frequency" ] ||
		{ echo "hub : $h absent ou différent (compatible, reg, 25 MHz, mode 3 ; ni pinctrl, ni vdd-supply, ni interruption)" >&2; return 1; }
	for x in 'pwr-en 10430000 gpg0 2' 'mcu-req 10430000 gpg4 1' 'mcu-resp 10430000 gpg4 2' \
		'host-req 15850000 gpa1 7' 'ap-sleep 15850000 gpa0 5'; do
		set -- $x
		[ "$(fdtget -t u "$b" $h $1-gpios 2>/dev/null)" = "$(fdtget -t u "$b" /soc@0/pinctrl@$2/$3-gpio-bank phandle 2>/dev/null) $4 0" ] ||
			{ echo "hub : $1-gpios n'est pas $3-$4 (actif haut)" >&2; return 1; }
	done
	return 0
}
# controle_dtb_rails DTB RAILS : les enfants de /soc@0/i2c@10920000/pmic@59
# (ztOS 0.6, ligne 12, branche 06-camera). RAILS vide : aucun enfant (la
# règle de FLASH=1 seul). Sinon : un seul enfant, « regulators », sans
# propriété, dont les enfants sont exactement les rails de RAILS, chacun de
# la table de s2mpb02-flash-b1lte, avec exactement regulator-name,
# regulator-min-microvolt = regulator-max-microvolt (le DT relevé,
# s2mpb02_pmic@59) et un phandle s'il est visé ; sans enfant ; jamais
# regulator-always-on ni regulator-boot-on.
controle_dtb_rails() {
	local b=$1 r=/soc@0/i2c@10920000/pmic@59 x n u
	if [ -z "${2-}" ]; then
		[ -z "$(fdtget -l "$b" $r 2>/dev/null)" ] || { echo "rails : enfant sous $r sans rail attendu" >&2; return 1; }
		return 0
	fi
	[ "$(fdtget -l "$b" $r 2>/dev/null | paste -sd' ')" = regulators ] && [ -z "$(fdtget -p "$b" $r/regulators 2>/dev/null)" ] ||
		{ echo "rails : $r doit avoir un seul enfant, regulators, sans propriété" >&2; return 1; }
	[ "$(fdtget -l "$b" $r/regulators 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "$(printf '%s\n' $2 | LC_ALL=C sort | paste -sd' ')" ] ||
		{ echo "rails : rails de $r/regulators autres que « $2 »" >&2; return 1; }
	for x in $2; do
		case $x in
		buck2) n=VDD_EXT_1P3_PB02 u=1300000 ;; ldo4) n=VDDD_1.05V_WIDESUB u=1050000 ;;
		ldo8) n=VDDIO_1.8V_WIDESUB u=1800000 ;; ldo15) n=VDDA_2.8V_WIDESUB u=2800000 ;;
		ldo5) n=VDDD_1.05V_VT u=1050000 ;; ldo6) n=VDDIO_1.8V_VT u=1800000 ;;
		ldo13) n=VDDA_2.95V_VT u=2950000 ;; ldo16) n=VDDAF_2.8V_VT u=2800000 ;;
		*) echo "rails : « ${x:0:20} » hors de la table de s2mpb02-flash-b1lte" >&2; return 1 ;;
		esac
		[ "$(fdtget -p "$b" $r/regulators/$x 2>/dev/null | grep -vx phandle | LC_ALL=C sort | paste -sd' ')" = "regulator-max-microvolt regulator-min-microvolt regulator-name" ] &&
			[ "$(fdtget -t s "$b" $r/regulators/$x regulator-name 2>/dev/null)" = "$n" ] &&
			[ "$(fdtget -t u "$b" $r/regulators/$x regulator-min-microvolt 2>/dev/null)" = $u ] &&
			[ "$(fdtget -t u "$b" $r/regulators/$x regulator-max-microvolt 2>/dev/null)" = $u ] &&
			[ -z "$(fdtget -l "$b" $r/regulators/$x 2>/dev/null)" ] ||
			{ echo "rails : $x autre que $n à $u µV, ou une propriété (always-on, boot-on...) ou un enfant de plus" >&2; return 1; }
	done
	return 0
}
# controle_dtb_flash DTB FO HZ [RAILS] : relit le DTB construit. FO=0 : ni
# i2c@10920000, ni /clock-usi10-ipclk. FO=1 : /soc@0/i2c@10920000 exactement
# samsung,exynos9820-hsi2c puis samsung,exynosautov9-hsi2c, reg 0x10920000
# 0x1000, SPI 422 niveau haut, son horloge /clock-usi10-ipclk (fixe, à HZ),
# 100 kHz, le groupe hsi2c24-bus-pins de 06-live.dts, status okay, rien
# d'autre ; un seul enfant, pmic@59 (étiquette s2mpb02, le contrat de CAM=1
# de camera-05) : ztos,beyond1lte-s2mpb02-flash, reg 0x59, rien d'autre
# qu'un phandle (quand ztos,s2mpb02 de la caméra le vise, relu par
# controle_dtb_cam). Jamais de nœud usi@109200c0 (il écrirait le mode de l'USI10).
# ztOS 0.6 : sous pmic@59, rien, ou (RAILS) les seuls rails de la caméra
# (controle_dtb_rails) ; RAILS sans FO=1 est refusé.
controle_dtb_flash() {
	local b=$1 fo=$2 hz=$3 rails=${4-} p=/soc@0/i2c@10920000 ck g
	command -v fdtget >/dev/null || { echo "flash : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	fdtget -l "$b" / /soc@0 2>/dev/null | grep -qx 'usi@109200c0' &&
		{ echo "flash : nœud usi@109200c0 présent (il écrirait SW_CONF)" >&2; return 1; }
	if [ "$fo" = 0 ]; then
		[ -z "$rails" ] || { echo "flash : rails « ${rails:0:40} » sans FLASH=1" >&2; return 1; }
		fdtget -l "$b" / /soc@0 2>/dev/null | grep -qx 'i2c@10920000\|clock-usi10-ipclk' &&
			{ echo "flash : i2c@10920000 ou clock-usi10-ipclk présent sans FLASH=1" >&2; return 1; }
		return 0
	fi
	[ "$fo" = 1 ] || { echo "flash : FO=$fo (0 ou 1)" >&2; return 1; }
	ck=$(horloge "$b" clock-usi10-ipclk "$hz") || return 1
	g=$(groupe "$b" hsi2c24-bus-pins "gpp6-0 gpp6-1") || return 1
	[ "$(fdtget -t s "$b" $p compatible 2>/dev/null)" = "samsung,exynos9820-hsi2c samsung,exynosautov9-hsi2c" ] &&
		[ "$(fdtget -t u "$b" $p reg 2>/dev/null)" = "$((0x10920000)) 4096" ] &&
		[ "$(fdtget -t u "$b" $p interrupts 2>/dev/null)" = "0 422 4" ] &&
		[ "$(fdtget -t u "$b" $p clocks 2>/dev/null)" = "$ck" ] &&
		[ "$(fdtget -t s "$b" $p clock-names 2>/dev/null)" = hsi2c ] &&
		[ "$(fdtget -t u "$b" $p clock-frequency 2>/dev/null)" = 100000 ] &&
		[ "$(fdtget -t s "$b" $p pinctrl-names 2>/dev/null)" = default ] &&
		[ "$(fdtget -t u "$b" $p pinctrl-0 2>/dev/null)" = "$g" ] &&
		[ "$(fdtget -t s "$b" $p status 2>/dev/null)" = okay ] &&
		[ "$(props "$b" $p)" = "#address-cells #size-cells clock-frequency clock-names clocks compatible interrupts pinctrl-0 pinctrl-names reg status" ] ||
		{ echo "flash : $p absent ou différent (compatible, reg, SPI 422, horloge, 100 kHz, broches, status, ou une propriété de plus)" >&2; return 1; }
	[ "$(fdtget -l "$b" $p 2>/dev/null | paste -sd' ')" = pmic@59 ] &&
		[ "$(fdtget -t s "$b" $p/pmic@59 compatible 2>/dev/null)" = ztos,beyond1lte-s2mpb02-flash ] &&
		[ "$(fdtget -t u "$b" $p/pmic@59 reg 2>/dev/null)" = 89 ] &&
		case $(props "$b" $p/pmic@59) in "compatible reg" | "compatible phandle reg") ;; *) false ;; esac ||
		{ echo "flash : enfants de $p autres que pmic@59 (ztos,beyond1lte-s2mpb02-flash, 0x59)" >&2; return 1; }
	controle_dtb_rails "$b" "$rails" || return 1
	return 0
}
# <<< essai-capteurs
# Fonctions rejouées telles quelles par scripts/test-zveille-b1lte.sh.
# >>> veille
# choix_veille VALEUR PROFIL NOM : affiche une ligne vide (VALEUR vide : pas
# de zboot.veille, le BOOT de tous les jours) ou « essai » (BOOT d'essai des
# marches V2 et V3 de docs/seances/seance-energie-05.md, accord de x13alx du
# 2026-12-06 : profil root seulement, et NOM finissant par « -veille », pour
# qu'il ne se confonde pas avec un BOOT de tous les jours) ; code 1 sinon.
choix_veille() {
	local v=${1-} p=${2-} n=${3-}
	case $v in
	'') echo ;;
	essai)
		[ "$p" = root ] || { echo "VEILLE=essai : profil root seulement, pas « ${p:0:20} »" >&2; return 1; }
		case $n in *-veille) ;; *) echo "VEILLE=essai : le nom doit finir par -veille, pas « ${n:0:40} »" >&2; return 1 ;; esac
		echo essai ;;
	*) echo "VEILLE=${v:0:20} refusé (vide ou essai)" >&2; return 1 ;;
	esac
}
# controle_veille_cmdline LIGNE VE : VE vide, aucun zboot.veille sur la
# ligne ; VE=essai, exactement un, « zboot.veille=essai ». Code 1 sinon.
controle_veille_cmdline() {
	local g
	g=$(tr ' ' '\n' <<<"$1" | grep -E '^zboot\.veille=' | tr '\n' ' ')
	case ${2-}:$g in
	':' | 'essai:zboot.veille=essai ') return 0 ;;
	esac
	echo "ligne de commande : « ${g% } » refusé avec VEILLE=${2-} (zboot.veille=essai, une fois, seulement avec VEILLE=essai)" >&2
	return 1
}
# <<< veille
# Fonctions rejouées telles quelles par scripts/test-chg-man-b1lte.sh (cas R).
# >>> afc
# choix_afc VALEUR PROFIL NOM CHG VE : affiche une ligne vide (VALEUR vide :
# zboot.chg=afc refusé, le cas de tous les jours) ou « afc » (BOOT d'essai
# des marches A2 à A4 de docs/seances/seance-energie-05.md, décision de x13alx du
# 2026-12-06 : profil root seulement, NOM finissant par « -afc », sans
# argument de charge (CHG = reel, la valeur du profil root) et sans
# VEILLE=essai : jamais la veille et la charge rapide dans le même BOOT) ;
# code 1 sinon. Le BOOT ne suffit pas : sur la racine, wdt-pet.sh,
# guards/zchg et zchg-b1lte.service refusent afc ; ils ne sont levés que par
# les fichiers posés à la main pour la séance (scripts/telephone/afc).
choix_afc() {
	local v=${1-} p=${2-} n=${3-} c=${4-} ve=${5-}
	case $v in
	'') echo ;;
	essai)
		[ "$p" = root ] || { echo "AFC=essai : profil root seulement, pas « ${p:0:20} »" >&2; return 1; }
		case $n in *-afc) ;; *) echo "AFC=essai : le nom doit finir par -afc, pas « ${n:0:40} »" >&2; return 1 ;; esac
		[ "$c" = reel ] || { echo "AFC=essai : sans argument de charge (zboot.chg=${c:0:20} refusé)" >&2; return 1; }
		[ -z "$ve" ] || { echo "AFC=essai : jamais avec VEILLE=essai (veille et charge rapide dans des BOOT à part)" >&2; return 1; }
		echo afc ;;
	*) echo "AFC=${v:0:20} refusé (vide ou essai)" >&2; return 1 ;;
	esac
}
# controle_afc_cmdline LIGNE AF : AF vide, aucun zboot.chg=afc sur la ligne ;
# AF=afc, exactement un zboot.chg, « zboot.chg=afc », et aucun
# zboot.veille. Code 1 sinon.
controle_afc_cmdline() {
	local g v
	g=$(tr ' ' '\n' <<<"$1" | grep -E '^zboot\.chg=' | tr '\n' ' ')
	v=$(tr ' ' '\n' <<<"$1" | grep -cE '^zboot\.veille=')
	case ${2-}:$g in
	afc:'zboot.chg=afc ') [ "$v" = 0 ] && return 0 ;;
	afc:*) ;;
	*) case " $g" in *" zboot.chg=afc "*) ;; *) return 0 ;; esac ;;
	esac
	echo "ligne de commande : « ${g% } » refusé avec AFC=${2-} (zboot.chg=afc, une fois, sans zboot.veille, seulement avec AFC=essai)" >&2
	return 1
}
# <<< afc
# Fonctions rejouées telles quelles par scripts/test-cam-boot-b1lte.sh.
# >>> cam
# choix_cam VALEUR PROFIL PE HZ : affiche 0 (vide ou 0 : pas de caméra, le
# BOOT de tous les jours ; HZ doit alors être vide) ou 1 (BOOT d'essai de la
# marche K4 : profil root et PE=1, les bancs gpg2, gpg4, gpc0 et gpc1 en
# dépendent ; HZ obligatoire : l'horloge de I2C_CAM2, I2C_CAM2_IPCLK_HZ= de
# camera.sh, un entier de 1 MHz à 400 MHz, sans signe ni zéro de tête ;
# ztOS 0.6 : CLK obligatoire, la sortie CIS_CLK1 du socle, « &étiquette »
# suivi d'un index, nombre ou macro) ; code 1 sinon.
choix_cam() {
	local p=${2-} pe=${3-} hz=${4-} ck=${5-}
	case ${1:-0}:$p in
	0:*) [ -z "$hz$ck" ] || { echo "CAM_I2C_HZ ou SOCLE_CIS_CLK1 sans CAM=1" >&2; return 1; }; echo 0 ;;
	1:root)
		[ "$pe" = 1 ] || { echo "CAM=1 : exige PERIC=1 (bancs gpg2, gpg4, gpc0, gpc1)" >&2; return 1; }
		[[ $hz =~ ^[1-9][0-9]{6,8}$ ]] && [ "$hz" -le 400000000 ] ||
			{ echo "CAM=1 : CAM_I2C_HZ « ${hz:0:20} » absent ou hors de 1000000..400000000 (I2C_CAM2_IPCLK_HZ de camera.sh)" >&2; return 1; }
		[[ $ck =~ ^\&[a-z][a-z0-9_]*\ ([A-Z][A-Z0-9_]*|[0-9]+)$ ]] ||
			{ echo "CAM=1 : SOCLE_CIS_CLK1 « ${ck:0:40} » absent ou mal formé (« &étiquette INDEX », sortie CIS_CLK1 du socle)" >&2; return 1; }
		echo 1 ;;
	1:*) echo "CAM=1 : profil root seulement (BOOT d'essai de K4), pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "CAM=${1:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# choix_cam06 VALEUR PROFIL PE FO HZ CLK : ztOS 0.6, ligne 12 (branche
# 06-camera). Affiche 0 (vide ou 0 : ni l'ultra grand-angle ni ses rails ; HZ
# et CLK doivent être vides) ou 1 (BOOT d'essai de l'ultra grand-angle :
# profil root, PE=1 et FO=1, le S2MPB02 et son pilote ; HZ obligatoire,
# l'horloge de hsi2c@10870000 lue par la partie « cam » de la séance 052g,
# un entier de 1 MHz à 400 MHz ; CLK obligatoire, la sortie CIS_CLK3 du
# socle, « &étiquette » suivi d'un index, nombre ou macro) ; code 1 sinon.
choix_cam06() {
	local p=${2-} pe=${3-} fo=${4-} hz=${5-} ck=${6-}
	case ${1:-0}:$p in
	0:*) [ -z "$hz$ck" ] || { echo "CAM_I2C1_HZ ou SOCLE_CIS_CLK3 sans CAM06=1" >&2; return 1; }; echo 0 ;;
	1:root)
		[ "$pe" = 1 ] && [ "$fo" = 1 ] ||
			{ echo "CAM06=1 : exige PERIC=1 et FLASH=1 (bancs gpc0, gpc1, gpg0 ; le S2MPB02 et ses rails)" >&2; return 1; }
		[[ $hz =~ ^[1-9][0-9]{6,8}$ ]] && [ "$hz" -le 400000000 ] ||
			{ echo "CAM06=1 : CAM_I2C1_HZ « ${hz:0:20} » absent ou hors de 1000000..400000000 (partie cam de la séance 052g)" >&2; return 1; }
		[[ $ck =~ ^\&[a-z][a-z0-9_]*\ ([A-Z][A-Z0-9_]*|[0-9]+)$ ]] ||
			{ echo "CAM06=1 : SOCLE_CIS_CLK3 « ${ck:0:40} » absent ou mal formé (« &étiquette INDEX », sortie CIS_CLK3 du socle)" >&2; return 1; }
		echo 1 ;;
	1:*) echo "CAM06=1 : profil root seulement (BOOT d'essai de la 0.6), pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "CAM06=${1:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# controle_dts_cam DOSSIER DTS CA [CU] : avant toute construction. Chaque
# dtsi de caméra est inclus une fois quand il le faut, jamais sinon : cam
# et cam-avant-alims avec CA=1 (caméra avant), cam-ugA avec CU=1
# (CAM06=1), cam-alims (BUCK2, partagé) avec l'un ou l'autre. Avec l'un ou
# l'autre, un autre fichier inclus (et un seul) définit le nœud du S2MPB02
# sous son étiquette « s2mpb02: pmic@59 » (le pilote du flash le tient).
controle_dts_cam() {
	local d=$1 dts=$2 ca=$3 cu=${4:-0} inc n f k
	inc=$(sed -n 's/^#include "\(exynos9820-beyond1lte-[a-zA-Z0-9-]*\.dtsi\)"$/\1/p' "$d/$dts")
	case $ca:$cu in [01]:[01]) ;; *) echo "cam : CA=$ca CU=$cu (0 ou 1)" >&2; return 1 ;; esac
	for f in cam:$ca cam-avant-alims:$ca cam-ugA:$cu cam-alims:$((ca | cu)); do
		k=${f##*:} f=exynos9820-beyond1lte-${f%:*}.dtsi
		n=$(grep -cx "$f" <<<"$inc" || true)
		case $k:$n in
		0:0 | 1:1) ;;
		0:*) echo "cam : $f inclus sans l'option qui le demande (dtsi de la caméra inclus sans CAM=1 ou CAM06=1)" >&2; return 1 ;;
		*) echo "cam : $f inclus $n fois (attendu : une)" >&2; return 1 ;;
		esac
	done
	[ "$ca$cu" != 00 ] || return 0
	n=$(for f in $inc; do grep -lE '^[[:space:]]*s2mpb02: pmic@59 \{' "$d/$f" 2>/dev/null; done | grep -vc 'exynos9820-beyond1lte-cam[a-zA-Z-]*.dtsi$' || true)
	[ "$n" = 1 ] || { echo "cam : CAM=1 ou CAM06=1 sans le nœud du S2MPB02 (« s2mpb02: pmic@59 », BOOT FLASH=1) : $n fichier(s)" >&2; return 1; }
	return 0
}
# controle_dtb_cam DTB CA : relit le DTB construit (fdtget). CA=0 : aucun
# nœud /camera-avant (ni l'ancien camera@ sous /soc@0), aucun état cam-mclk-*
# sous PERIC1. CA=1 : /camera-avant exactement : compatible
# ztos,beyond1lte-cam-avant ; une horloge « mclk » (CIS_CLK1 du socle,
# 0.6 : plus aucun registre du CMU dans le nœud) ; cinq
# alimentations (0.6) : vddext, vddaf, avdd, dovdd, dvdd vers les rails
# buck2, ldo16, ldo13, ldo6, ldo5 de /soc@0/i2c@10920000/pmic@59 (reg
# 0x59 ; les rails eux-mêmes : controle_dtb_rails) ; reset-gpios gpg2 5,
# subcam-sel-gpios gpg4 3 (drapeaux 0) ; pinctrl-names repos et mclk,
# vers cam-mclk-repos (gpc1-5, fonction 1, pull-down) et cam-mclk-fn
# (gpc1-5, fonction 2, sans pull) ; status okay ; aucun enfant, rien d'autre.
# Avec ztos,i2c vers /soc@0/i2c@10880000 (camera-051), exactement :
# samsung,exynos9820-hsi2c et exynosautov9-hsi2c, reg 0x10880000 0x1000,
# SPI 412 niveau haut, son horloge /clock-i2c-cam2-ipclk (fixe, à HZ),
# 100 kHz, pinctrl default, on_i2c, off_i2c vers cam-i2c-entree (gpc0-4 et
# gpc0-5, fonction 0), cam-i2c-fn (fonction 2), cam-i2c-entree ; tirage et
# force 0 ; status okay ; aucun enfant. Jamais de nœud usi pour ce bus.
controle_dtb_cam() {
	local b=$1 ca=$2 hz=${3-} p=/camera-avant q=/soc@0/pinctrl@10830000 i=/soc@0/i2c@10880000 x ck
	command -v fdtget >/dev/null || { echo "cam : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	cam_ph() { fdtget -t u "$b" "$1" phandle 2>/dev/null || echo absent; }
	if [ "$ca" = 0 ]; then
		fdtget -l "$b" /soc@0 2>/dev/null | grep -q '^camera@\|^i2c@10880000$' && { echo "cam : nœud de la caméra ou de I2C_CAM2 sans CAM=1" >&2; return 1; }
		fdtget -l "$b" / 2>/dev/null | grep -qx 'camera-avant' && { echo "cam : nœud /camera-avant sans CAM=1" >&2; return 1; }
		fdtget -l "$b" / 2>/dev/null | grep -qx 'clock-i2c-cam2-ipclk' && { echo "cam : horloge de I2C_CAM2 sans CAM=1" >&2; return 1; }
		fdtget -l "$b" $q 2>/dev/null | grep -q '^cam-' && { echo "cam : état de broches de la caméra sans CAM=1" >&2; return 1; }
		return 0
	fi
	[ "$ca" = 1 ] || { echo "cam : CA=$ca (0 ou 1)" >&2; return 1; }
	[ "$(fdtget -t s "$b" $p compatible 2>/dev/null)" = ztos,beyond1lte-cam-avant ] &&
		[ "$(fdtget -t s "$b" $p clock-names 2>/dev/null)" = mclk ] &&
		[ -n "$(fdtget -t u "$b" $p clocks 2>/dev/null)" ] &&
		[ "$(fdtget -t s "$b" $p status 2>/dev/null)" = okay ] &&
		[ "$(fdtget -t s "$b" $p pinctrl-names 2>/dev/null)" = "repos mclk" ] ||
		{ echo "cam : $p absent ou différent (compatible, horloge mclk, status, pinctrl-names)" >&2; return 1; }
	fdtget -l "$b" /soc@0 2>/dev/null | grep -q '^camera@' && { echo "cam : ancien nœud camera@ sous /soc@0 (registres du CMU)" >&2; return 1; }
	[ "$(fdtget -p "$b" $p 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "avdd-supply clock-names clocks compatible dovdd-supply dvdd-supply pinctrl-0 pinctrl-1 pinctrl-names reset-gpios status subcam-sel-gpios vddaf-supply vddext-supply ztos,i2c" ] &&
		[ -z "$(fdtget -l "$b" $p 2>/dev/null)" ] ||
		{ echo "cam : $p porte autre chose (propriété ou enfant)" >&2; return 1; }
	[ "$(fdtget -t u "$b" $p reset-gpios 2>/dev/null)" = "$(cam_ph /soc@0/pinctrl@10430000/gpg2-gpio-bank) 5 0" ] &&
		[ "$(fdtget -t u "$b" $p subcam-sel-gpios 2>/dev/null)" = "$(cam_ph /soc@0/pinctrl@10430000/gpg4-gpio-bank) 3 0" ] ||
		{ echo "cam : reset-gpios autre que gpg2 5, ou subcam-sel-gpios autre que gpg4 3" >&2; return 1; }
	for x in vddext:buck2 vddaf:ldo16 avdd:ldo13 dovdd:ldo6 dvdd:ldo5; do
		[ "$(fdtget -t u "$b" $p ${x%:*}-supply 2>/dev/null)" = "$(cam_ph /soc@0/i2c@10920000/pmic@59/regulators/${x#*:})" ] ||
			{ echo "cam : ${x%:*}-supply ne vise pas le rail ${x#*:} du S2MPB02" >&2; return 1; }
	done
	[ "$(fdtget -t u "$b" /soc@0/i2c@10920000/pmic@59 reg 2>/dev/null)" = 89 ] ||
		{ echo "cam : /soc@0/i2c@10920000/pmic@59 absent ou pas à 0x59" >&2; return 1; }
	for x in 'repos 0 1 1' 'fn 1 2 0'; do
		set -- $x
		[ "$(fdtget -t u "$b" $p pinctrl-$2 2>/dev/null)" = "$(cam_ph $q/cam-mclk-$1)" ] &&
			[ "$(fdtget -p "$b" $q/cam-mclk-$1 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "phandle samsung,pin-drv samsung,pin-function samsung,pin-pud samsung,pins" ] &&
			[ "$(fdtget -t s "$b" $q/cam-mclk-$1 samsung,pins 2>/dev/null)" = gpc1-5 ] &&
			[ "$(fdtget -t u "$b" $q/cam-mclk-$1 samsung,pin-function 2>/dev/null)" = $3 ] &&
			[ "$(fdtget -t u "$b" $q/cam-mclk-$1 samsung,pin-pud 2>/dev/null)" = $4 ] &&
			[ "$(fdtget -t u "$b" $q/cam-mclk-$1 samsung,pin-drv 2>/dev/null)" = 0 ] ||
			{ echo "cam : pinctrl-$2 : $q/cam-mclk-$1 absent ou autre que gpc1-5, fonction $3, pull $4, drive 0" >&2; return 1; }
	done
	# I2C_CAM2 (camera-051)
	ck=$(fdtget -t u "$b" /clock-i2c-cam2-ipclk phandle 2>/dev/null) &&
		[ "$(fdtget -t s "$b" /clock-i2c-cam2-ipclk compatible 2>/dev/null)" = fixed-clock ] &&
		[ "$(fdtget -t u "$b" /clock-i2c-cam2-ipclk clock-frequency 2>/dev/null)" = "$hz" ] ||
		{ echo "cam : /clock-i2c-cam2-ipclk absent ou pas à « ${hz:0:20} » Hz" >&2; return 1; }
	[ "$(fdtget -t u "$b" $p ztos,i2c 2>/dev/null)" = "$(cam_ph $i)" ] ||
		{ echo "cam : ztos,i2c ne vise pas $i" >&2; return 1; }
	[ "$(fdtget -t s "$b" $i compatible 2>/dev/null)" = "samsung,exynos9820-hsi2c samsung,exynosautov9-hsi2c" ] &&
		[ "$(fdtget -t u "$b" $i reg 2>/dev/null)" = "$((0x10880000)) 4096" ] &&
		[ "$(fdtget -t u "$b" $i interrupts 2>/dev/null)" = "0 412 4" ] &&
		[ "$(fdtget -t u "$b" $i clocks 2>/dev/null)" = "$ck" ] &&
		[ "$(fdtget -t s "$b" $i clock-names 2>/dev/null)" = hsi2c ] &&
		[ "$(fdtget -t u "$b" $i clock-frequency 2>/dev/null)" = 100000 ] &&
		[ "$(fdtget -t s "$b" $i pinctrl-names 2>/dev/null)" = "default on_i2c off_i2c" ] &&
		[ "$(fdtget -t u "$b" $i pinctrl-0 2>/dev/null)" = "$(cam_ph $q/cam-i2c-entree)" ] &&
		[ "$(fdtget -t u "$b" $i pinctrl-1 2>/dev/null)" = "$(cam_ph $q/cam-i2c-fn)" ] &&
		[ "$(fdtget -t u "$b" $i pinctrl-2 2>/dev/null)" = "$(cam_ph $q/cam-i2c-entree)" ] &&
		[ "$(fdtget -t s "$b" $i status 2>/dev/null)" = okay ] &&
		[ "$(fdtget -p "$b" $i 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "#address-cells #size-cells clock-frequency clock-names clocks compatible interrupts phandle pinctrl-0 pinctrl-1 pinctrl-2 pinctrl-names reg status" ] &&
		[ -z "$(fdtget -l "$b" $i 2>/dev/null)" ] ||
		{ echo "cam : $i absent ou différent (compatible, reg, SPI 412, horloge, 100 kHz, broches, status, propriété ou enfant de plus)" >&2; return 1; }
	for x in 'entree 0' 'fn 2'; do
		set -- $x
		[ "$(fdtget -p "$b" $q/cam-i2c-$1 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "phandle samsung,pin-drv samsung,pin-function samsung,pin-pud samsung,pins" ] &&
			[ "$(fdtget -t s "$b" $q/cam-i2c-$1 samsung,pins 2>/dev/null)" = "gpc0-4 gpc0-5" ] &&
			[ "$(fdtget -t u "$b" $q/cam-i2c-$1 samsung,pin-function 2>/dev/null)" = $2 ] &&
			[ "$(fdtget -t u "$b" $q/cam-i2c-$1 samsung,pin-pud 2>/dev/null)" = 0 ] &&
			[ "$(fdtget -t u "$b" $q/cam-i2c-$1 samsung,pin-drv 2>/dev/null)" = 0 ] ||
			{ echo "cam : $q/cam-i2c-$1 absent ou autre que gpc0-4 gpc0-5, fonction $2, tirage 0, force 0" >&2; return 1; }
	done
	fdtget -l "$b" /soc@0 2>/dev/null | grep -q '^usi@108800c0$' && { echo "cam : nœud usi@108800c0 présent" >&2; return 1; }
	[ "$(fdtget -l "$b" $q 2>/dev/null | grep '^cam-' | paste -sd' ')" = "cam-i2c-entree cam-i2c-fn cam-mclk-repos cam-mclk-fn" ] ||
		{ echo "cam : autres états cam-* sous $q" >&2; return 1; }
	return 0
}
# dtb_sans_cam DTB SORTIE [HO] : copie du DTB sans ce que CAM=1 y ajoute (le
# nœud, le bus I2C_CAM2 et son horloge, les quatre états de broches, le
# phandle des bancs gpg2 et gpg4), pour que controle_dtb_peric relise le reste
# tel quel. HO=1 (le hub, fusion dans lot-05) : le phandle de gpg4 reste, le
# hub s'en sert (mcu-req, mcu-resp). BO=1 (BT=1, 0.5.2) : le phandle de gpg2
# reste, le Bluetooth s'en sert (device-wakeup-gpios).
dtb_sans_cam() {
	command -v fdtput >/dev/null || { echo "cam : fdtput introuvable (paquet device-tree-compiler)" >&2; return 1; }
	cp "$1" "$2" &&
		fdtput -r "$2" /camera-avant /soc@0/i2c@10880000 /clock-i2c-cam2-ipclk \
			/soc@0/pinctrl@10830000/cam-mclk-repos /soc@0/pinctrl@10830000/cam-mclk-fn \
			/soc@0/pinctrl@10830000/cam-i2c-entree /soc@0/pinctrl@10830000/cam-i2c-fn || return 1
	[ "${4:-0}" = 1 ] || fdtput -d "$2" /soc@0/pinctrl@10430000/gpg2-gpio-bank phandle || return 1
	[ "${3:-0}" = 1 ] || fdtput -d "$2" /soc@0/pinctrl@10430000/gpg4-gpio-bank phandle
}
# controle_dtb_cam06 DTB CU HZ : relit le DTB construit (fdtget ; ztOS 0.6,
# ligne 12). CU=0 : ni i2c@10870000, ni csis@17040000, ni
# /clock-i2c-cam1-ipclk, ni état cam1-* ou cam-mclk3-* sous PERIC1. CU=1 :
# /clock-i2c-cam1-ipclk fixe à HZ ; /soc@0/i2c@10870000 exactement :
# samsung,exynos9820-hsi2c puis exynosautov9-hsi2c, reg 0x10870000 0x1000,
# SPI 411 niveau haut, cette horloge, 100 kHz, default, on_i2c, off_i2c vers
# cam1-i2c-entree (gpc0-2 et gpc0-3, fonction 0), cam1-i2c-fn (fonction 2),
# cam1-i2c-entree, tirage et force 0, status okay ; un seul enfant,
# camera@2d : samsung,s5k3p9, reg 0x2d, une horloge « mclk » (CIS_CLK3 du
# socle), vddext, avdd, dvdd, dovdd vers les rails buck2, ldo15, ldo4, ldo8,
# reset gpg0 3 actif bas, repos et mclk vers cam-mclk3-repos (gpc1-7,
# fonction 1, pull-down) et cam-mclk3-fn (fonction 2, sans tirage),
# orientation arrière, un port (4 voies, 1 027 MHz) ; rien d'autre.
# /soc@0/csis@17040000 « disabled » (CAM06_CSIS n'est pas posé ici). Jamais
# de nœud usi@108700c0.
controle_dtb_cam06() {
	local b=$1 cu=$2 hz=${3-} q=/soc@0/pinctrl@10830000 i=/soc@0/i2c@10870000 c ck x e
	command -v fdtget >/dev/null || { echo "cam06 : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	ph06() { fdtget -t u "$b" "$1" phandle 2>/dev/null || echo absent; }
	if [ "$cu" = 0 ]; then
		fdtget -l "$b" /soc@0 2>/dev/null | grep -qx 'i2c@10870000\|csis@17040000' &&
			{ echo "cam06 : hsi2c@10870000 ou csis@17040000 sans CAM06=1" >&2; return 1; }
		fdtget -l "$b" / 2>/dev/null | grep -qx 'clock-i2c-cam1-ipclk' && { echo "cam06 : horloge de I2C_CAM1 sans CAM06=1" >&2; return 1; }
		fdtget -l "$b" $q 2>/dev/null | grep -q '^cam1-\|^cam-mclk3-' && { echo "cam06 : état de broches de l'ultra grand-angle sans CAM06=1" >&2; return 1; }
		return 0
	fi
	[ "$cu" = 1 ] || { echo "cam06 : CU=$cu (0 ou 1)" >&2; return 1; }
	ck=$(fdtget -t u "$b" /clock-i2c-cam1-ipclk phandle 2>/dev/null) &&
		[ "$(fdtget -t s "$b" /clock-i2c-cam1-ipclk compatible 2>/dev/null)" = fixed-clock ] &&
		[ "$(fdtget -t u "$b" /clock-i2c-cam1-ipclk clock-frequency 2>/dev/null)" = "$hz" ] ||
		{ echo "cam06 : /clock-i2c-cam1-ipclk absent ou pas à « ${hz:0:20} » Hz" >&2; return 1; }
	[ "$(fdtget -t s "$b" $i compatible 2>/dev/null)" = "samsung,exynos9820-hsi2c samsung,exynosautov9-hsi2c" ] &&
		[ "$(fdtget -t u "$b" $i reg 2>/dev/null)" = "$((0x10870000)) 4096" ] &&
		[ "$(fdtget -t u "$b" $i interrupts 2>/dev/null)" = "0 411 4" ] &&
		[ "$(fdtget -t u "$b" $i clocks 2>/dev/null)" = "$ck" ] &&
		[ "$(fdtget -t s "$b" $i clock-names 2>/dev/null)" = hsi2c ] &&
		[ "$(fdtget -t u "$b" $i clock-frequency 2>/dev/null)" = 100000 ] &&
		[ "$(fdtget -t s "$b" $i pinctrl-names 2>/dev/null)" = "default on_i2c off_i2c" ] &&
		[ "$(fdtget -t u "$b" $i pinctrl-0 2>/dev/null)" = "$(ph06 $q/cam1-i2c-entree)" ] &&
		[ "$(fdtget -t u "$b" $i pinctrl-1 2>/dev/null)" = "$(ph06 $q/cam1-i2c-fn)" ] &&
		[ "$(fdtget -t u "$b" $i pinctrl-2 2>/dev/null)" = "$(ph06 $q/cam1-i2c-entree)" ] &&
		[ "$(fdtget -t s "$b" $i status 2>/dev/null)" = okay ] &&
		[ "$(fdtget -p "$b" $i 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "#address-cells #size-cells clock-frequency clock-names clocks compatible interrupts pinctrl-0 pinctrl-1 pinctrl-2 pinctrl-names reg status" ] &&
		[ "$(fdtget -l "$b" $i 2>/dev/null | paste -sd' ')" = camera@2d ] ||
		{ echo "cam06 : $i absent ou différent (compatible, reg, SPI 411, horloge, 100 kHz, broches, status, propriété ou enfant de plus)" >&2; return 1; }
	for x in 'entree 0' 'fn 2'; do
		set -- $x
		[ "$(fdtget -p "$b" $q/cam1-i2c-$1 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "phandle samsung,pin-drv samsung,pin-function samsung,pin-pud samsung,pins" ] &&
			[ "$(fdtget -t s "$b" $q/cam1-i2c-$1 samsung,pins 2>/dev/null)" = "gpc0-2 gpc0-3" ] &&
			[ "$(fdtget -t u "$b" $q/cam1-i2c-$1 samsung,pin-function 2>/dev/null)" = $2 ] &&
			[ "$(fdtget -t u "$b" $q/cam1-i2c-$1 samsung,pin-pud 2>/dev/null)" = 0 ] &&
			[ "$(fdtget -t u "$b" $q/cam1-i2c-$1 samsung,pin-drv 2>/dev/null)" = 0 ] ||
			{ echo "cam06 : $q/cam1-i2c-$1 absent ou autre que gpc0-2 gpc0-3, fonction $2, tirage 0, force 0" >&2; return 1; }
	done
	c=$i/camera@2d
	[ "$(fdtget -t s "$b" $c compatible 2>/dev/null)" = samsung,s5k3p9 ] &&
		[ "$(fdtget -t u "$b" $c reg 2>/dev/null)" = 45 ] &&
		[ "$(fdtget -t s "$b" $c clock-names 2>/dev/null)" = mclk ] &&
		[ -n "$(fdtget -t u "$b" $c clocks 2>/dev/null)" ] &&
		[ "$(fdtget -t u "$b" $c orientation 2>/dev/null)" = 1 ] &&
		[ "$(fdtget -t s "$b" $c pinctrl-names 2>/dev/null)" = "repos mclk" ] &&
		[ "$(fdtget -t u "$b" $c reset-gpios 2>/dev/null)" = "$(ph06 /soc@0/pinctrl@10430000/gpg0-gpio-bank) 3 1" ] &&
		[ "$(fdtget -p "$b" $c 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "avdd-supply clock-names clocks compatible dovdd-supply dvdd-supply orientation pinctrl-0 pinctrl-1 pinctrl-names reg reset-gpios vddext-supply" ] &&
		[ "$(fdtget -l "$b" $c 2>/dev/null | paste -sd' ')" = port ] &&
		[ "$(fdtget -t u "$b" $c/port/endpoint data-lanes 2>/dev/null)" = "1 2 3 4" ] &&
		[ "$(fdtget -t u "$b" $c/port/endpoint link-frequencies 2>/dev/null)" = "0 1027000000" ] ||
		{ echo "cam06 : $c absent ou différent (compatible, 0x2d, mclk, reset gpg0-3 actif bas, broches, port, propriété de plus)" >&2; return 1; }
	for x in vddext:buck2 avdd:ldo15 dvdd:ldo4 dovdd:ldo8; do
		[ "$(fdtget -t u "$b" $c ${x%:*}-supply 2>/dev/null)" = "$(ph06 /soc@0/i2c@10920000/pmic@59/regulators/${x#*:})" ] ||
			{ echo "cam06 : ${x%:*}-supply ne vise pas le rail ${x#*:} du S2MPB02" >&2; return 1; }
	done
	for x in 'repos 0 1 1' 'fn 1 2 0'; do
		set -- $x
		[ "$(fdtget -t u "$b" $c pinctrl-$2 2>/dev/null)" = "$(ph06 $q/cam-mclk3-$1)" ] &&
			[ "$(fdtget -p "$b" $q/cam-mclk3-$1 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "phandle samsung,pin-drv samsung,pin-function samsung,pin-pud samsung,pins" ] &&
			[ "$(fdtget -t s "$b" $q/cam-mclk3-$1 samsung,pins 2>/dev/null)" = gpc1-7 ] &&
			[ "$(fdtget -t u "$b" $q/cam-mclk3-$1 samsung,pin-function 2>/dev/null)" = $3 ] &&
			[ "$(fdtget -t u "$b" $q/cam-mclk3-$1 samsung,pin-pud 2>/dev/null)" = $4 ] &&
			[ "$(fdtget -t u "$b" $q/cam-mclk3-$1 samsung,pin-drv 2>/dev/null)" = 0 ] ||
			{ echo "cam06 : pinctrl-$2 : $q/cam-mclk3-$1 absent ou autre que gpc1-7, fonction $3, pull $4, drive 0" >&2; return 1; }
	done
	[ "$(fdtget -t s "$b" /soc@0/csis@17040000 status 2>/dev/null)" = disabled ] ||
		{ echo "cam06 : /soc@0/csis@17040000 absent ou pas « disabled » (le récepteur attend le socle)" >&2; return 1; }
	fdtget -l "$b" /soc@0 2>/dev/null | grep -q '^usi@108700c0$' && { echo "cam06 : nœud usi@108700c0 présent" >&2; return 1; }
	e=$(fdtget -l "$b" $q 2>/dev/null | grep '^cam1-\|^cam-mclk3-' | paste -sd' ')
	[ "$e" = "cam1-i2c-entree cam1-i2c-fn cam-mclk3-repos cam-mclk3-fn" ] ||
		{ echo "cam06 : états de l'ultra grand-angle sous $q autres que les quatre attendus (« $e »)" >&2; return 1; }
	return 0
}
# dtb_sans_cam06 DTB SORTIE [HO] : copie du DTB sans ce que CAM06=1 y ajoute
# (le bus I2C_CAM1 et son horloge, le récepteur, les quatre états de broches,
# le phandle du banc gpg0), pour controle_dtb_peric. HO=1 : le phandle de
# gpg0 reste, le hub s'en sert (pwr-en).
dtb_sans_cam06() {
	command -v fdtput >/dev/null || { echo "cam06 : fdtput introuvable (paquet device-tree-compiler)" >&2; return 1; }
	cp "$1" "$2" &&
		fdtput -r "$2" /soc@0/i2c@10870000 /clock-i2c-cam1-ipclk /soc@0/csis@17040000 \
			/soc@0/pinctrl@10830000/cam1-i2c-entree /soc@0/pinctrl@10830000/cam1-i2c-fn \
			/soc@0/pinctrl@10830000/cam-mclk3-repos /soc@0/pinctrl@10830000/cam-mclk3-fn || return 1
	[ "${3:-0}" = 1 ] || fdtput -d "$2" /soc@0/pinctrl@10430000/gpg0-gpio-bank phandle
}
# <<< cam
# Fonctions rejouées telles quelles par scripts/test-repos-b1lte.sh.
# >>> repos
# choix_repos VALEUR PROFIL : affiche 0 (vide ou 0 : pas de module de repos,
# le BOOT de tous les jours) ou 1 (BOOT d'essai des états de repos, profil
# root seulement) ; code 1 sinon.
choix_repos() {
	case ${1:-0}:${2-} in
	0:*) echo 0 ;;
	1:root) echo 1 ;;
	1:*) echo "REPOS=1 : profil root seulement (BOOT d'essai de C2), pas « ${2:0:20} »" >&2; return 1 ;;
	*) echo "REPOS=${1:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# <<< repos
# Fonctions rejouées telles quelles par scripts/test-zbt-b1lte.sh.
# >>> bt
# choix_bt VALEUR PROFIL HZ PE : affiche 0 (vide ou 0 : pas de Bluetooth ;
# HZ doit alors être vide) ou 1 (ztOS 0.5.2 : le Bluetooth tenu par le noyau,
# profil root ou sysdata, qui vaut root ici ; HZ obligatoire, un entier de
# 1 MHz à 400 MHz, sans signe ni zéro de tête, lu à la marche B1 ; PE=1
# obligatoire, BT_WAKE étant sur PERIC0) ; code 1 sinon.
choix_bt() {
	local p=${2-} hz=${3-} pe=${4-}
	case ${1:-0}:$p in
	0:*) [ -z "$hz" ] || { echo "BT_UART_HZ sans BT=1" >&2; return 1; }; echo 0 ;;
	1:root)
		[[ $hz =~ ^[1-9][0-9]{6,8}$ ]] && [ "$hz" -le 400000000 ] ||
			{ echo "BT=1 : BT_UART_HZ « ${hz:0:20} » absent ou hors de 1000000..400000000 (la valeur lue à la marche B1)" >&2; return 1; }
		[ "$pe" = 1 ] || { echo "BT=1 : PERIC=1 obligatoire (BT_WAKE, gpg2-0, est sur PERIC0)" >&2; return 1; }
		echo 1 ;;
	1:*) echo "BT=1 : profils root et sysdata seulement, pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "BT=${1:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# choix_bt_vitesse BO VITESSE : la vitesse de travail du lien (max-speed du
# nœud bluetooth). BO=0 : VITESSE vide, rien d'affiché. BO=1 : 3000000 par
# défaut (vide), ou 115200, le repli de docs/reference/29, 3.6 (pas de
# changement de vitesse) ; rien d'autre. Code 1 sinon.
choix_bt_vitesse() {
	case ${1-}:${2-} in
	0:) return 0 ;;
	0:*) echo "BT_MAX_SPEED sans BT=1" >&2; return 1 ;;
	1:|1:3000000) echo 3000000 ;;
	1:115200) echo 115200 ;;
	*) echo "BT_MAX_SPEED « ${2:0:20} » refusé (3000000 ou 115200)" >&2; return 1 ;;
	esac
}
# controle_dtb_bt DTB BO HZ VITESSE : relit le DTB construit (fdtget, dtc).
# Partout : aucun « samsung,pins » ne nomme gpm12 ni gpm13 (bus du MAX77705),
# et rien ne référence leurs bancs (pas de phandle sur gpm12-gpio-bank ni
# gpm13-gpio-bank) ; le contrôleur CMGP n'a ni état ni propriété au-delà de
# compatible, reg, status. BO=0 : ni syscon@10821000, ni usi@108400c0, ni
# serial@10840000, ni alias serial1 ; CMGP désactivé. BO=1 :
#   syscon@10821000 (« samsung,exynos9820-peric1-sysreg », « syscon », un
#   mot) ; usi@108400c0 (samsung,exynos850-usi, 0x40, mode UART, clkreq-on,
#   sysreg vers ce syscon, décalage 0) ; son seul enfant serial@10840000
#   (samsung,exynos8895-uart, 0xc0, FIFO 256, SPI 408, horloges uart et
#   clk_uart_baud0, uart-has-rtscts, état bt-uart-pins) ; son seul enfant
#   bluetooth (brcm,bcm4329-bt, shutdown gpm8-0, device-wakeup gpg2-0,
#   host-wakeup gpa2-3 front montant, max-speed VITESSE, états bt-en,
#   bt-wake, bt-host-wake) ; les quatre états, valeur par valeur ; CMGP,
#   ALIVE et PERIC0 actifs ; les 32 bancs gpm0..gpm31 (SPI 85..116) ; les
#   deux horloges fixes à HZ ; alias serial1 et pinctrl2 ; aucun nœud
#   usi@10821000.
controle_dtb_bt() {
	local b=$1 bo=$2 hz=$3 v=${4-} c i s f u d k
	local Y=/soc@0/syscon@10821000 U=/soc@0/usi@108400c0 S=/soc@0/usi@108400c0/serial@10840000
	local N=/soc@0/usi@108400c0/serial@10840000/bluetooth M=/soc@0/pinctrl@15c30000
	local A=/soc@0/pinctrl@15850000 P0=/soc@0/pinctrl@10430000
	command -v fdtget >/dev/null && command -v dtc >/dev/null || { echo "bt : fdtget ou dtc introuvable (paquet device-tree-compiler)" >&2; return 1; }
	bt_props() { fdtget -p "$b" "$1" 2>/dev/null | LC_ALL=C sort | paste -sd' '; }
	bt_ph() { fdtget -t u "$b" "$1" phandle 2>/dev/null; }
	# partout : le bus du chargeur jamais nommé ni référencé
	dtc -q -I dtb -O dts "$b" 2>/dev/null | grep -E 'samsung,pins = .*"gpm1[23]-' >/dev/null &&
		{ echo "bt : un état de broche nomme gpm12 ou gpm13 (bus du MAX77705)" >&2; return 1; }
	for i in 12 13; do
		bt_props $M/gpm$i-gpio-bank | grep -qw phandle && { echo "bt : le banc gpm$i est référencé" >&2; return 1; }
	done
	[ "$(bt_props $M)" = "compatible reg status" ] || { echo "bt : $M porte autre chose que compatible, reg, status ($(bt_props $M))" >&2; return 1; }
	if [ "$bo" = 0 ]; then
		for c in syscon@10821000 usi@108400c0 serial@10840000; do
			fdtget -l "$b" /soc@0 2>/dev/null | grep -qx "$c" && { echo "bt : $c présent sans BT=1" >&2; return 1; }
		done
		fdtget -t s "$b" /aliases serial1 >/dev/null 2>&1 && { echo "bt : alias serial1 sans BT=1" >&2; return 1; }
		[ "$(fdtget -t s "$b" $M status 2>/dev/null)" = disabled ] || { echo "bt : CMGP actif sans BT=1" >&2; return 1; }
		[ -z "$v" ] || { echo "bt : vitesse sans BT=1" >&2; return 1; }
		return 0
	fi
	[ "$bo" = 1 ] || { echo "bt : BO=$bo (0 ou 1)" >&2; return 1; }
	[[ $v =~ ^(3000000|115200)$ ]] || { echo "bt : vitesse « $v » (3000000 ou 115200)" >&2; return 1; }
	# le registre SW_CONF seul, en syscon
	[ "$(fdtget -t s "$b" $Y compatible 2>/dev/null | tr '\n' ' ')" = "samsung,exynos9820-peric1-sysreg syscon " ] &&
		[ "$(fdtget -t u "$b" $Y reg 2>/dev/null)" = "$((0x10821000)) 4" ] && [ "$(bt_props $Y)" = "compatible phandle reg" ] ||
		{ echo "bt : $Y absent ou différent (compatible, un mot)" >&2; return 1; }
	# l'USI
	[ "$(fdtget -t s "$b" $U compatible 2>/dev/null)" = samsung,exynos850-usi ] &&
		[ "$(fdtget -t u "$b" $U reg 2>/dev/null)" = "$((0x108400c0)) 64" ] &&
		[ "$(fdtget -t u "$b" $U samsung,mode 2>/dev/null)" = 1 ] &&
		[ "$(fdtget -t u "$b" $U samsung,sysreg 2>/dev/null)" = "$(bt_ph $Y) 0" ] &&
		[ "$(fdtget -t s "$b" $U clock-names 2>/dev/null)" = "pclk ipclk" ] &&
		[ "$(bt_props $U)" = "#address-cells #size-cells clock-names clocks compatible ranges reg samsung,clkreq-on samsung,mode samsung,sysreg" ] &&
		[ "$(fdtget -l "$b" $U 2>/dev/null)" = serial@10840000 ] ||
		{ echo "bt : $U absent ou différent (compatible, reg, mode UART, sysreg, clkreq-on, horloges, un seul enfant)" >&2; return 1; }
	# le port
	[ "$(fdtget -t s "$b" $S compatible 2>/dev/null)" = samsung,exynos8895-uart ] &&
		[ "$(fdtget -t u "$b" $S reg 2>/dev/null)" = "$((0x10840000)) 192" ] &&
		[ "$(fdtget -t u "$b" $S reg-io-width 2>/dev/null)" = 4 ] &&
		[ "$(fdtget -t u "$b" $S samsung,uart-fifosize 2>/dev/null)" = 256 ] &&
		[ "$(fdtget -t u "$b" $S interrupts 2>/dev/null)" = "0 408 4" ] &&
		[ "$(fdtget -t s "$b" $S clock-names 2>/dev/null)" = "uart clk_uart_baud0" ] &&
		[ "$(fdtget -t u "$b" $S pinctrl-0 2>/dev/null)" = "$(bt_ph $A/bt-uart-pins)" ] &&
		[ "$(bt_props $S)" = "clock-names clocks compatible interrupts pinctrl-0 pinctrl-names reg reg-io-width samsung,uart-fifosize uart-has-rtscts" ] &&
		[ "$(fdtget -l "$b" $S 2>/dev/null)" = bluetooth ] ||
		{ echo "bt : $S absent ou différent (compatible, reg 0xc0, FIFO, SPI 408, horloges, broches, rtscts, un seul enfant)" >&2; return 1; }
	# la puce
	[ "$(fdtget -t s "$b" $N compatible 2>/dev/null)" = brcm,bcm4329-bt ] &&
		[ "$(fdtget -t u "$b" $N shutdown-gpios 2>/dev/null)" = "$(bt_ph $M/gpm8-gpio-bank) 0 0" ] &&
		[ "$(fdtget -t u "$b" $N device-wakeup-gpios 2>/dev/null)" = "$(bt_ph $P0/gpg2-gpio-bank) 0 0" ] &&
		[ "$(fdtget -t u "$b" $N interrupt-parent 2>/dev/null)" = "$(bt_ph $A/gpa2-gpio-bank)" ] &&
		[ "$(fdtget -t u "$b" $N interrupts 2>/dev/null)" = "3 1" ] &&
		[ "$(fdtget -t s "$b" $N interrupt-names 2>/dev/null)" = host-wakeup ] &&
		[ "$(fdtget -t u "$b" $N max-speed 2>/dev/null)" = "$v" ] &&
		[ "$(fdtget -t u "$b" $N pinctrl-0 2>/dev/null)" = "$(bt_ph $M/bt-en-pins) $(bt_ph $P0/bt-wake-pins) $(bt_ph $A/bt-host-wake-pins)" ] &&
		[ "$(bt_props $N)" = "compatible device-wakeup-gpios interrupt-names interrupt-parent interrupts max-speed pinctrl-0 pinctrl-names shutdown-gpios" ] &&
		[ -z "$(fdtget -l "$b" $N 2>/dev/null)" ] ||
		{ echo "bt : $N absent ou différent (compatible, gpm8-0, gpg2-0, gpa2-3, max-speed $v, états)" >&2; return 1; }
	# les états, valeur par valeur (releves/06-live.dts, voir le dtsi)
	for s in "$A/bt-uart-pins|gpq0-3 gpq0-2 gpq0-1 gpq0-0|2|3|0|" "$A/bt-host-wake-pins|gpa2-3|15|1||" \
		"$P0/bt-wake-pins|gpg2-0|1|0||3 0" "$M/bt-en-pins|gpm8-0|1|0||"; do
		IFS='|' read -r c i f u d k <<<"$s"
		[ "$(fdtget -t s "$b" "$c" samsung,pins 2>/dev/null | tr '\n' ' ')" = "$i " ] &&
			[ "$(fdtget -t u "$b" "$c" samsung,pin-function 2>/dev/null)" = "$f" ] &&
			[ "$(fdtget -t u "$b" "$c" samsung,pin-pud 2>/dev/null)" = "$u" ] &&
			[ "$(fdtget -t u "$b" "$c" samsung,pin-drv 2>/dev/null)" = "$d" ] &&
			[ "$(fdtget -t u "$b" "$c" samsung,pin-con-pdn 2>/dev/null) $(fdtget -t u "$b" "$c" samsung,pin-pud-pdn 2>/dev/null)" = "${k:- }" ] ||
			{ echo "bt : état $c absent ou différent ($i : fonction $f, pull $u)" >&2; return 1; }
	done
	# les contrôleurs, les 32 bancs du CMGP
	for c in $M $A $P0; do
		[ "$(fdtget -t s "$b" $c status 2>/dev/null)" = okay ] || { echo "bt : $c inactif" >&2; return 1; }
	done
	s="wakeup-interrupt-controller"
	for i in $(seq 0 31); do
		s="$s gpm$i-gpio-bank"
		[ "$(fdtget -t u "$b" $M/gpm$i-gpio-bank interrupts 2>/dev/null)" = "0 $((85 + i)) 4" ] ||
			{ echo "bt : banc gpm$i absent ou pas sur SPI $((85 + i))" >&2; return 1; }
	done
	[ "$(fdtget -l "$b" $M 2>/dev/null | paste -sd' ')" = "$s bt-en-pins" ] ||
		{ echo "bt : $M : bancs ou états autres que gpm0..gpm31 et bt-en-pins" >&2; return 1; }
	[ "$(fdtget -t s "$b" $M/wakeup-interrupt-controller compatible 2>/dev/null)" = samsung,exynos7-wakeup-eint ] ||
		{ echo "bt : CMGP sans wakeup-interrupt-controller (exynos7)" >&2; return 1; }
	for c in clock-uart-bt-pclk clock-uart-bt-ipclk; do
		[ "$(fdtget -t s "$b" /$c compatible 2>/dev/null)" = fixed-clock ] &&
			[ "$(fdtget -t u "$b" /$c clock-frequency 2>/dev/null)" = "$hz" ] ||
			{ echo "bt : /$c absent ou pas à $hz Hz" >&2; return 1; }
	done
	[ "$(fdtget -t s "$b" /aliases serial1 2>/dev/null)" = $S ] || { echo "bt : alias serial1 autre que $S" >&2; return 1; }
	[ "$(fdtget -t s "$b" /aliases pinctrl2 2>/dev/null)" = $M ] || { echo "bt : alias pinctrl2 autre que $M" >&2; return 1; }
	fdtget -l "$b" / /soc@0 2>/dev/null | grep -q '^usi@10821000$' && { echo "bt : nœud usi@10821000 présent" >&2; return 1; }
	return 0
}
# <<< bt
# Fonctions rejouées telles quelles par scripts/test-rtc-b1lte.sh.
# >>> rtc
# choix_rtc VALEUR PROFIL : affiche 0 (vide ou 0 : le BOOT de tous les
# jours) ou 1 (BOOT d'essai de la RTC, voie B : profil root seulement, qui a
# KEYS=1, donc pinctrl@15850000 actif) ; code 1 sinon.
choix_rtc() {
	local v=${1:-0} p=${2-}
	case $v:$p in
	0:*) echo 0 ;;
	1:root) echo 1 ;;
	1:*) echo "RTC=1 : profil root seulement (BOOT d'essai), pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "RTC=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# controle_dtb_rtc DTB RO : relit le DTB construit (fdtget, et dtc pour
# RO=0). RO=0 : ni rtc@203c000 sous /soc@0, ni zrtc-irq-pins sous
# pinctrl@15850000, ni aucun nœud « ztos,beyond1lte-s2mps19-rtc ». RO=1 :
# /soc@0/rtc@203c000 exactement ztos,beyond1lte-s2mps19-rtc, reg
# 0x0203c000/0x2d000 (sram) et 0x15900000/0x1000 (mbox), gpa0-1 niveau bas
# (8), l'état « zrtc-irq » (et lui seul : jamais « default »), wakeup-source,
# canal 2, speedy 0, initdata 0x7000, rien d'autre ; zrtc-irq-pins : gpa0-1,
# fonction 0xf, tirage 3, force 3 (06-live.dts l.300-307) ; pinctrl@15850000
# « okay ».
controle_dtb_rtc() {
	local b=$1 ro=$2 p=/soc@0/rtc@203c000 q=/soc@0/pinctrl@15850000 g
	command -v fdtget >/dev/null || { echo "rtc : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	if [ "$ro" = 0 ]; then
		fdtget -l "$b" /soc@0 2>/dev/null | grep -qx 'rtc@203c000' &&
			{ echo "rtc : rtc@203c000 présent sans RTC=1" >&2; return 1; }
		fdtget -l "$b" $q 2>/dev/null | grep -qx 'zrtc-irq-pins' &&
			{ echo "rtc : zrtc-irq-pins présent sans RTC=1" >&2; return 1; }
		"${DTC:-dtc}" -q -I dtb -O dts "$b" > /dev/null 2>&1 || { echo "rtc : ${DTC:-dtc} ne relit pas $b" >&2; return 1; }
		"${DTC:-dtc}" -q -I dtb -O dts "$b" 2>/dev/null | grep -q 'ztos,beyond1lte-s2mps19-rtc' &&
			{ echo "rtc : un nœud ztos,beyond1lte-s2mps19-rtc sans RTC=1" >&2; return 1; }
		return 0
	fi
	[ "$ro" = 1 ] || { echo "rtc : RO=$ro (0 ou 1)" >&2; return 1; }
	[ "$(fdtget -t s "$b" $q status 2>/dev/null)" = okay ] || { echo "rtc : $q n'est pas « okay » (KEYS ?)" >&2; return 1; }
	g=$q/zrtc-irq-pins
	[ "$(fdtget -p "$b" $g 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "phandle samsung,pin-drv samsung,pin-function samsung,pin-pud samsung,pins" ] &&
		[ "$(fdtget -t s "$b" $g samsung,pins 2>/dev/null)" = gpa0-1 ] &&
		[ "$(fdtget -t u "$b" $g samsung,pin-function 2>/dev/null)" = 15 ] &&
		[ "$(fdtget -t u "$b" $g samsung,pin-pud 2>/dev/null)" = 3 ] &&
		[ "$(fdtget -t u "$b" $g samsung,pin-drv 2>/dev/null)" = 3 ] ||
		{ echo "rtc : $g absent ou autre que gpa0-1, fonction 0xf, tirage 3, force 3" >&2; return 1; }
	[ "$(fdtget -t s "$b" $p compatible 2>/dev/null)" = ztos,beyond1lte-s2mps19-rtc ] &&
		[ "$(fdtget -t u "$b" $p reg 2>/dev/null)" = "$((0x0203c000)) $((0x2d000)) $((0x15900000)) 4096" ] &&
		[ "$(fdtget -t s "$b" $p reg-names 2>/dev/null)" = "sram mbox" ] &&
		[ "$(fdtget -t u "$b" $p interrupts-extended 2>/dev/null)" = "$(fdtget -t u "$b" $q/gpa0-gpio-bank phandle 2>/dev/null) 1 8" ] &&
		[ "$(fdtget -t s "$b" $p pinctrl-names 2>/dev/null)" = zrtc-irq ] &&
		[ "$(fdtget -t u "$b" $p pinctrl-0 2>/dev/null)" = "$(fdtget -t u "$b" $g phandle 2>/dev/null)" ] &&
		[ "$(fdtget -t u "$b" $p ztos,acpm-channel 2>/dev/null)" = 2 ] &&
		[ "$(fdtget -t u "$b" $p ztos,speedy-channel 2>/dev/null)" = 0 ] &&
		[ "$(fdtget -t u "$b" $p ztos,initdata 2>/dev/null)" = $((0x7000)) ] &&
		[ "$(fdtget -p "$b" $p 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "compatible interrupts-extended pinctrl-0 pinctrl-names reg reg-names wakeup-source ztos,acpm-channel ztos,initdata ztos,speedy-channel" ] ||
		{ echo "rtc : $p absent ou différent (compatible, reg, gpa0-1 niveau bas, état zrtc-irq, canal, speedy, initdata, ou une propriété de plus)" >&2; return 1; }
	[ -z "$(fdtget -l "$b" $p 2>/dev/null)" ] || { echo "rtc : $p a un enfant" >&2; return 1; }
	return 0
}
# <<< rtc
# Fonctions rejouées telles quelles par scripts/test-max77705-b1lte.sh.
# >>> max77705
# choix_max77705 VALEUR PROFIL : affiche 0 (vide ou 0 : aucun nœud de la
# MAX77705, nos scripts parlent seuls à la puce ; c'est aussi la coupure,
# principe 5) ou 1 (marche 2 de la ligne 4 de la 0.5.2,
# docs/versions/052-max77705.md : le noyau tient le cœur 0x66 et la jauge
# 0x36 ; profil root seulement, qui a KEYS=1, donc pinctrl@15850000 actif ;
# sysdata, le BOOT du téléphone en forme B, est root à ce point) ; code 1
# sinon. La recovery n'a jamais ces nœuds dans la 0.5.2 (réponse
# provisoire à Q6).
choix_max77705() {
	local v=${1:-0} p=${2-}
	case $v:$p in
	0:*) echo 0 ;;
	1:root) echo 1 ;;
	1:*) echo "MAX77705=1 : profil root seulement, pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "MAX77705=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# controle_dtb_max77705 DTB MO : relit le DTB construit (fdtget, et dtc pour
# MO=0). Le bus /soc@0/i2c@15d60000 (USI_CMGP3) doit être « okay » (muic).
# MO=0 : aucun enfant sur le bus, aucun nœud « maxim,max77705* », pas de
# max77705-irq-pins, pas de zone batterie-thermal. MO=1 : sur le bus,
# exactement fuel-gauge@36 et
# pmic@66 (jamais charger@69, typec@25, ni leds ou haptic sous le cœur) ;
# jauge : maxim,max77705-battery, reg 0x36, rsns 5000 µΩ, sans interruption
# (pas d'alerte, Q3), capteur thermique à 0 cellule, rien d'autre ; zone
# batterie-thermal : la jauge, 5 s, un seul point, critique à 60 °C (lot
# « BOOT de sécurité » du 2026-12-13) ; cœur : maxim,max77705, reg 0x66,
# gpa1-6 niveau bas, état « default » = max77705-irq-pins, contrôleur
# d'interruption à 1 cellule, aucun enfant, rien d'autre ;
# max77705-irq-pins : gpa1-6, fonction 0xf, tirage 0, force 0
# (06-live.dts l.216-222) ; pinctrl@15850000 « okay ».
# VO (3e argument, 0 par défaut ; marche 3) : avec VO=1, le cœur a un seul
# enfant, « haptic », que controle_dtb_vibreur relit ; jamais de voyants.
controle_dtb_max77705() {
	local b=$1 mo=$2 vo=${3:-0} i=/soc@0/i2c@15d60000 q=/soc@0/pinctrl@15850000 g c f z
	command -v fdtget >/dev/null || { echo "max77705 : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	[ "$(fdtget -t s "$b" $i status 2>/dev/null)" = okay ] || { echo "max77705 : $i n'est pas « okay » (muic ?)" >&2; return 1; }
	g=$q/max77705-irq-pins
	if [ "$mo" = 0 ]; then
		[ -z "$(fdtget -l "$b" $i 2>/dev/null)" ] || { echo "max77705 : un nœud sur $i sans MAX77705=1" >&2; return 1; }
		fdtget -l "$b" $q 2>/dev/null | grep -qx 'max77705-irq-pins' &&
			{ echo "max77705 : max77705-irq-pins présent sans MAX77705=1" >&2; return 1; }
		"${DTC:-dtc}" -q -I dtb -O dts "$b" > /dev/null 2>&1 || { echo "max77705 : ${DTC:-dtc} ne relit pas $b" >&2; return 1; }
		"${DTC:-dtc}" -q -I dtb -O dts "$b" 2>/dev/null | grep -q '"maxim,max77705' &&
			{ echo "max77705 : un nœud maxim,max77705* sans MAX77705=1" >&2; return 1; }
		fdtget -l "$b" /thermal-zones 2>/dev/null | grep -qx batterie-thermal &&
			{ echo "max77705 : zone batterie-thermal sans MAX77705=1 (pas de jauge)" >&2; return 1; }
		return 0
	fi
	[ "$mo" = 1 ] || { echo "max77705 : MO=$mo (0 ou 1)" >&2; return 1; }
	[ "$(fdtget -t s "$b" $q status 2>/dev/null)" = okay ] || { echo "max77705 : $q n'est pas « okay » (KEYS ?)" >&2; return 1; }
	[ "$(fdtget -l "$b" $i 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "fuel-gauge@36 pmic@66" ] ||
		{ echo "max77705 : sur $i, autre chose que fuel-gauge@36 et pmic@66 (chargeur ? prise ?)" >&2; return 1; }
	[ "$(fdtget -p "$b" $g 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "phandle samsung,pin-drv samsung,pin-function samsung,pin-pud samsung,pins" ] &&
		[ "$(fdtget -t s "$b" $g samsung,pins 2>/dev/null)" = gpa1-6 ] &&
		[ "$(fdtget -t u "$b" $g samsung,pin-function 2>/dev/null)" = 15 ] &&
		[ "$(fdtget -t u "$b" $g samsung,pin-pud 2>/dev/null)" = 0 ] &&
		[ "$(fdtget -t u "$b" $g samsung,pin-drv 2>/dev/null)" = 0 ] ||
		{ echo "max77705 : $g absent ou autre que gpa1-6, fonction 0xf, tirage 0, force 0" >&2; return 1; }
	f=$i/fuel-gauge@36
	[ "$(fdtget -t s "$b" $f compatible 2>/dev/null)" = maxim,max77705-battery ] &&
		[ "$(fdtget -t u "$b" $f reg 2>/dev/null)" = $((0x36)) ] &&
		[ "$(fdtget -t u "$b" $f maxim,rsns-microohm 2>/dev/null)" = 5000 ] &&
		[ "$(fdtget -t u "$b" $f '#thermal-sensor-cells' 2>/dev/null)" = 0 ] &&
		[ "$(fdtget -p "$b" $f 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "#thermal-sensor-cells compatible maxim,rsns-microohm phandle reg" ] &&
		[ -z "$(fdtget -l "$b" $f 2>/dev/null)" ] ||
		{ echo "max77705 : $f absent ou différent (compatible, reg, rsns 5000, capteur thermique, ou une propriété de plus : interruption ?)" >&2; return 1; }
	# zone de la batterie (lot « BOOT de sécurité » du 2026-12-13) : la
	# jauge, relevé 5 s, un seul point, critique à 60 °C
	z=/thermal-zones/batterie-thermal
	[ "$(fdtget -t u "$b" $z thermal-sensors 2>/dev/null)" = "$(fdtget -t u "$b" $f phandle 2>/dev/null)" ] &&
		[ "$(fdtget -t u "$b" $z polling-delay 2>/dev/null)" = 5000 ] &&
		[ "$(fdtget -t u "$b" $z polling-delay-passive 2>/dev/null)" = 0 ] &&
		[ "$(fdtget -l "$b" $z/trips 2>/dev/null | paste -sd' ')" = batterie-critique ] &&
		[ "$(fdtget -t s "$b" $z/trips/batterie-critique type 2>/dev/null)" = critical ] &&
		[ "$(fdtget -t u "$b" $z/trips/batterie-critique temperature 2>/dev/null)" = 60000 ] &&
		[ "$(fdtget -t u "$b" $z/trips/batterie-critique hysteresis 2>/dev/null)" = 2000 ] &&
		[ "$(fdtget -l "$b" $z 2>/dev/null)" = trips ] ||
		{ echo "max77705 : $z absente ou différente (capteur = la jauge, relevé 5 s, un seul point : critique à 60 °C)" >&2; return 1; }
	c=$i/pmic@66
	[ "$(fdtget -t s "$b" $c compatible 2>/dev/null)" = maxim,max77705 ] &&
		[ "$(fdtget -t u "$b" $c reg 2>/dev/null)" = $((0x66)) ] &&
		[ "$(fdtget -t u "$b" $c interrupt-parent 2>/dev/null)" = "$(fdtget -t u "$b" $q/gpa1-gpio-bank phandle 2>/dev/null)" ] &&
		[ "$(fdtget -t u "$b" $c interrupts 2>/dev/null)" = "6 8" ] &&
		[ "$(fdtget -t s "$b" $c pinctrl-names 2>/dev/null)" = default ] &&
		[ "$(fdtget -t u "$b" $c pinctrl-0 2>/dev/null)" = "$(fdtget -t u "$b" $g phandle 2>/dev/null)" ] &&
		[ "$(fdtget -t u "$b" $c '#interrupt-cells' 2>/dev/null)" = 1 ] &&
		[ "$(fdtget -p "$b" $c 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "#interrupt-cells compatible interrupt-controller interrupt-parent interrupts pinctrl-0 pinctrl-names reg" ] ||
		{ echo "max77705 : $c absent ou différent (compatible, reg, gpa1-6 niveau bas, état default, contrôleur, ou une propriété de plus)" >&2; return 1; }
	case $vo in
	0) [ -z "$(fdtget -l "$b" $c 2>/dev/null)" ] || { echo "max77705 : $c a un enfant (vibreur ? voyants ?)" >&2; return 1; } ;;
	1) [ "$(fdtget -l "$b" $c 2>/dev/null | paste -sd' ')" = haptic ] || { echo "max77705 : $c n'a pas exactement l'enfant « haptic » (VIBREUR=1 ; voyants ?)" >&2; return 1; } ;;
	*) echo "max77705 : VO=$vo (0 ou 1)" >&2; return 1 ;;
	esac
	return 0
}
# choix_vibreur VALEUR PROFIL MO PE : affiche 0 (vide ou 0 : rien du vibreur)
# ou 1 (marche 3 de la ligne 4 de la 0.5.2, docs/versions/052-max77705.md
# section 14 : le vibreur tenu par le noyau ; profil root seulement, MO=1
# obligatoire (le vibreur est une cellule du cœur), PE=1 obligatoire (gpg1-7
# et gpp3-1 sont sur PERIC0)) ; code 1 sinon.
choix_vibreur() {
	local v=${1:-0} p=${2-} mo=${3-} pe=${4-}
	case $v:$p in
	0:*) echo 0 ;;
	1:root)
		[ "$mo" = 1 ] || { echo "VIBREUR=1 : MAX77705=1 obligatoire (le vibreur est une cellule du cœur)" >&2; return 1; }
		[ "$pe" = 1 ] || { echo "VIBREUR=1 : PERIC=1 obligatoire (gpg1-7 et gpp3-1 sont sur PERIC0)" >&2; return 1; }
		echo 1 ;;
	1:*) echo "VIBREUR=1 : profil root seulement, pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "VIBREUR=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# controle_dtb_vibreur DTB VO : relit le DTB construit (fdtget). VO=0 : pas
# de pwm@10510000, pas de regulator-vibreur, pas de vib-pwm-pins, pas de
# nœud « maxim,max77705-haptic ». VO=1 : exactement ce que pose
# exynos9820-beyond1lte-vibreur.dtsi :
#  - /soc@0/pwm@10510000 : samsung,exynos4210-pwm, reg 0x10510000 0x1000,
#    sortie 1 SEULE, 3 cellules, horloge oscclk (26 MHz) nommée « timers »,
#    pas de status (actif), pas de pinctrl ;
#  - /regulator-vibreur : regulator-fixed « haptic », gpg1-7 actif haut,
#    enable-active-high, boot-on et always-on, sans tension ;
#  - pinctrl@10430000/vib-pwm-pins : gpp3-1, fonction 2, tirage 1, sans force ;
#  - pmic@66/haptic : maxim,max77705-haptic, haptic-supply = le régulateur,
#    pwms = <pwm 1 48828 0>, état « default » = vib-pwm-pins, rien d'autre.
controle_dtb_vibreur() {
	local b=$1 vo=$2 w=/soc@0/pwm@10510000 r=/regulator-vibreur
	local g=/soc@0/pinctrl@10430000/vib-pwm-pins h=/soc@0/i2c@15d60000/pmic@66/haptic
	local x pw pr pg osc g1
	command -v fdtget >/dev/null || { echo "vibreur : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	if [ "$vo" = 0 ]; then
		for x in $w $r $g $h; do
			fdtget -p "$b" "$x" >/dev/null 2>&1 && { echo "vibreur : $x présent sans VIBREUR=1" >&2; return 1; }
		done
		return 0
	fi
	[ "$vo" = 1 ] || { echo "vibreur : VO=$vo (0 ou 1)" >&2; return 1; }
	osc=$(fdtget -t u "$b" /clock-osc phandle 2>/dev/null)
	[ "$(fdtget -t u "$b" /clock-osc clock-frequency 2>/dev/null)" = 26000000 ] && [ -n "$osc" ] ||
		{ echo "vibreur : /clock-osc absent, sans phandle ou pas à 26 MHz" >&2; return 1; }
	[ "$(fdtget -t s "$b" $w compatible 2>/dev/null)" = samsung,exynos4210-pwm ] &&
		[ "$(fdtget -t u "$b" $w reg 2>/dev/null)" = "$((0x10510000)) 4096" ] &&
		[ "$(fdtget -t u "$b" $w samsung,pwm-outputs 2>/dev/null)" = 1 ] &&
		[ "$(fdtget -t u "$b" $w '#pwm-cells' 2>/dev/null)" = 3 ] &&
		[ "$(fdtget -t u "$b" $w clocks 2>/dev/null)" = "$osc" ] &&
		[ "$(fdtget -t s "$b" $w clock-names 2>/dev/null)" = timers ] &&
		[ "$(fdtget -p "$b" $w 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "#pwm-cells clock-names clocks compatible phandle reg samsung,pwm-outputs" ] &&
		[ -z "$(fdtget -l "$b" $w 2>/dev/null)" ] ||
		{ echo "vibreur : $w absent ou différent (compatible, reg, sortie 1 seule, 3 cellules, oscclk « timers », ou une propriété de plus : status, pinctrl ?)" >&2; return 1; }
	pw=$(fdtget -t u "$b" $w phandle)
	g1=$(fdtget -t u "$b" /soc@0/pinctrl@10430000/gpg1-gpio-bank phandle 2>/dev/null)
	[ "$(fdtget -t s "$b" $r compatible 2>/dev/null)" = regulator-fixed ] &&
		[ "$(fdtget -t s "$b" $r regulator-name 2>/dev/null)" = haptic ] &&
		[ -n "$g1" ] && [ "$(fdtget -t u "$b" $r gpio 2>/dev/null)" = "$g1 7 0" ] &&
		[ "$(fdtget -p "$b" $r 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "compatible enable-active-high gpio phandle regulator-always-on regulator-boot-on regulator-name" ] ||
		{ echo "vibreur : $r absent ou différent (regulator-fixed « haptic », gpg1-7 actif haut, boot-on, always-on, sans tension)" >&2; return 1; }
	pr=$(fdtget -t u "$b" $r phandle)
	[ "$(fdtget -t s "$b" $g samsung,pins 2>/dev/null)" = gpp3-1 ] &&
		[ "$(fdtget -t u "$b" $g samsung,pin-function 2>/dev/null)" = 2 ] &&
		[ "$(fdtget -t u "$b" $g samsung,pin-pud 2>/dev/null)" = 1 ] &&
		[ "$(fdtget -p "$b" $g 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "phandle samsung,pin-function samsung,pin-pud samsung,pins" ] ||
		{ echo "vibreur : $g absent ou autre que gpp3-1, fonction 2, tirage 1 (sans force)" >&2; return 1; }
	pg=$(fdtget -t u "$b" $g phandle)
	[ "$(fdtget -t s "$b" $h compatible 2>/dev/null)" = maxim,max77705-haptic ] &&
		[ "$(fdtget -t u "$b" $h haptic-supply 2>/dev/null)" = "$pr" ] &&
		[ "$(fdtget -t u "$b" $h pwms 2>/dev/null)" = "$pw 1 48828 0" ] &&
		[ "$(fdtget -t s "$b" $h pinctrl-names 2>/dev/null)" = default ] &&
		[ "$(fdtget -t u "$b" $h pinctrl-0 2>/dev/null)" = "$pg" ] &&
		[ "$(fdtget -p "$b" $h 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "compatible haptic-supply pinctrl-0 pinctrl-names pwms" ] &&
		[ -z "$(fdtget -l "$b" $h 2>/dev/null)" ] ||
		{ echo "vibreur : $h absent ou différent (compatible, alimentation, pwms <pwm 1 48828 0>, état default = vib-pwm-pins, ou une propriété de plus)" >&2; return 1; }
	return 0
}
# <<< max77705
# Fonctions rejouées telles quelles par scripts/test-tmu-b1lte.sh.
# >>> tmu
# choix_tmu VALEUR PROFIL : affiche 0 (vide ou 0 : pas de pilote du TMU, pas
# de zone du SoC ; c'est aussi la coupure par reconstruction, et le BOOT de
# secours) ou 1 (lot « BOOT de sécurité » du 2026-12-13,
# docs/etudes/etude-surchauffe.md point 4 : notre pilote du TMU, lecture
# seule, et les zones de exynos9820-beyond1lte-tmu.dtsi ; profil root
# seulement, sysdata l'étant à ce point) ; code 1 sinon.
choix_tmu() {
	local v=${1:-0} p=${2-}
	case $v:$p in
	0:*) echo 0 ;;
	1:root) echo 1 ;;
	1:*) echo "TMU=1 : profils root et sysdata seulement, pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "TMU=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# controle_dtb_tmu DTB TM : relit le DTB construit (fdtget, et dtc pour
# TM=0). TM=0 : aucun nœud « ztos,exynos9820-tmu-lecture », aucune des cinq
# zones du SoC. TM=1 : /soc@0/tmu@10090000 tel que le dtsi le pose (blocs
# TOP et SUB de 0x800, portes de CMU_PERIS sur 8 octets, une cellule, rien
# d'autre), et les cinq zones de l'arbre d'origine (releves/06-live.dts
# l.13505-13621 et 13627 et suivantes) : capteur = id de l'origine, relevé
# 1 s, point critique 115 °C, passif 83 °C (BIG, MID), 88 °C (G3D), aucun
# pour LITTLE et ISP ; aucune autre zone que celles-là et batterie-thermal.
controle_dtb_tmu() {
	local b=$1 tm=$2 n=/soc@0/tmu@10090000 z ph id pa pp t zone
	command -v fdtget >/dev/null || { echo "tmu : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	if [ "$tm" = 0 ]; then
		"${DTC:-dtc}" -q -I dtb -O dts "$b" > /dev/null 2>&1 || { echo "tmu : ${DTC:-dtc} ne relit pas $b" >&2; return 1; }
		"${DTC:-dtc}" -q -I dtb -O dts "$b" 2>/dev/null | grep -q '"ztos,exynos9820-tmu-lecture"' &&
			{ echo "tmu : un nœud ztos,exynos9820-tmu-lecture sans TMU=1" >&2; return 1; }
		for z in big mid little g3d isp; do
			fdtget -l "$b" /thermal-zones 2>/dev/null | grep -qx "$z-thermal" &&
				{ echo "tmu : zone $z-thermal sans TMU=1" >&2; return 1; }
		done
		return 0
	fi
	[ "$tm" = 1 ] || { echo "tmu : TM=$tm (0 ou 1)" >&2; return 1; }
	[ "$(fdtget -t s "$b" $n compatible 2>/dev/null)" = ztos,exynos9820-tmu-lecture ] &&
		[ "$(fdtget -t u "$b" $n reg 2>/dev/null)" = "$((0x10090000)) $((0x800)) $((0x100a0000)) $((0x800)) $((0x10022048)) 8" ] &&
		[ "$(fdtget -t s "$b" $n reg-names 2>/dev/null | paste -sd' ')" = "top sub portes" ] &&
		[ "$(fdtget -t u "$b" $n '#thermal-sensor-cells' 2>/dev/null)" = 1 ] &&
		[ "$(fdtget -p "$b" $n 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "#thermal-sensor-cells compatible phandle reg reg-names" ] &&
		[ -z "$(fdtget -l "$b" $n 2>/dev/null)" ] ||
		{ echo "tmu : $n absent ou différent (compatible, blocs, portes, cellules, ou une propriété de plus : interruption ?)" >&2; return 1; }
	ph=$(fdtget -t u "$b" $n phandle 2>/dev/null)
	# nom id passif(m°C, 0 = aucun) relevé-passif(ms)
	while read -r zone id pa pp; do
		z=/thermal-zones/$zone-thermal
		[ "$(fdtget -t u "$b" $z thermal-sensors 2>/dev/null)" = "$ph $id" ] &&
			[ "$(fdtget -t u "$b" $z polling-delay 2>/dev/null)" = 1000 ] &&
			[ "$(fdtget -t u "$b" $z polling-delay-passive 2>/dev/null)" = "$pp" ] &&
			[ "$(fdtget -t s "$b" $z/trips/$zone-critique type 2>/dev/null)" = critical ] &&
			[ "$(fdtget -t u "$b" $z/trips/$zone-critique temperature 2>/dev/null)" = "$(critique_tmu110 "${T110:-0}")" ] &&
			[ "$(fdtget -t u "$b" $z/trips/$zone-critique hysteresis 2>/dev/null)" = 5000 ] ||
			{ echo "tmu : $z absent ou différent (capteur $id, relevé 1 s, critique $(critique_tmu110 "${T110:-0}") m°C)" >&2; return 1; }
		if [ "$pa" = 0 ]; then
			t="$zone-critique"
		else
			t="$zone-critique $zone-passif"
			[ "$(fdtget -t s "$b" $z/trips/$zone-passif type 2>/dev/null)" = passive ] &&
				[ "$(fdtget -t u "$b" $z/trips/$zone-passif temperature 2>/dev/null)" = "$pa" ] &&
				[ "$(fdtget -t u "$b" $z/trips/$zone-passif hysteresis 2>/dev/null)" = 5000 ] ||
				{ echo "tmu : $z, point passif absent ou autre que $pa m°C" >&2; return 1; }
		fi
		[ "$(fdtget -l "$b" $z/trips 2>/dev/null | LC_ALL=C sort | paste -sd' ')" = "$(printf '%s\n' $t | LC_ALL=C sort | paste -sd' ')" ] &&
			[ -z "$(fdtget -l "$b" $z/trips/$zone-critique 2>/dev/null)" ] &&
			[ "$(fdtget -l "$b" $z 2>/dev/null)" = trips ] ||
			{ echo "tmu : $z, d'autres points que « $t », ou un refroidissement" >&2; return 1; }
	done <<'ZONES'
big 0 83000 50
mid 1 83000 50
little 2 0 0
g3d 3 88000 100
isp 4 0 0
ZONES
	[ "$(fdtget -l "$b" /thermal-zones 2>/dev/null | grep -vx batterie-thermal | LC_ALL=C sort | paste -sd' ')" = "big-thermal g3d-thermal isp-thermal little-thermal mid-thermal" ] ||
		{ echo "tmu : d'autres zones que les cinq du SoC et batterie-thermal" >&2; return 1; }
	return 0
}
# TMU110 (décision de x13alx, 2026-12-14 : scripts/fragment-socle-build-boot.sh, point 11
# choix_tmu110 VALEUR TM : VALEUR vide = défaut (décision de x13alx : 110 °C),
# c'est-à-dire 1 avec TMU=1 et 0 sans ; 0 ou 1 explicites ; 1 seulement avec
# TMU=1 (les zones n'existent pas sans lui) ; code 1 sinon.
choix_tmu110() {
	local v=${1-} tm=${2:-0}
	[ -n "$v" ] || { [ "$tm" = 1 ] && v=1 || v=0; }
	case $v:$tm in
	0:*) echo 0 ;;
	1:1) echo 1 ;;
	1:*) echo "TMU110=1 : demande TMU=1 (les zones du SoC)" >&2; return 1 ;;
	*) echo "TMU110=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# critique_tmu110 T110 : la température critique attendue, en m°C
critique_tmu110() { [ "${1:-0}" = 1 ] && echo 110000 || echo 115000; }
# controle_dtb_tmu110 DTB T110 TM : relit le DTB. TM=0 : rien à voir. Sinon :
# les cinq points critiques à la valeur choisie, hystérésis 5 °C, type
# critical ; les points passifs inchangés (83, 83, 88 °C) et sous le point
# critique ; aucun autre point « critical » ou « hot ».
controle_dtb_tmu110() {
	local b=$1 v=$2 tm=$3 z c n
	command -v fdtget >/dev/null || { echo "tmu110 : fdtget introuvable" >&2; return 1; }
	case $v in 0|1) ;; *) echo "tmu110 : T110=$v (0 ou 1)" >&2; return 1 ;; esac
	if [ "$tm" != 1 ]; then
		[ "$v" = 0 ] || { echo "tmu110 : T110=1 sans TMU=1" >&2; return 1; }
		return 0
	fi
	c=$(critique_tmu110 "$v")
	for z in big mid little g3d isp; do
		n=/thermal-zones/$z-thermal/trips/$z-critique
		[ "$(fdtget -t s "$b" $n type 2>/dev/null)" = critical ] &&
			[ "$(fdtget -t u "$b" $n temperature 2>/dev/null)" = "$c" ] &&
			[ "$(fdtget -t u "$b" $n hysteresis 2>/dev/null)" = 5000 ] ||
			{ echo "tmu110 : $n : critique $c m°C attendu" >&2; return 1; }
		for n in $(fdtget -l "$b" /thermal-zones/$z-thermal/trips 2>/dev/null); do
			case $n in $z-critique) continue ;; esac
			[ "$(fdtget -t s "$b" /thermal-zones/$z-thermal/trips/$n type 2>/dev/null)" = passive ] &&
				[ "$(fdtget -t u "$b" /thermal-zones/$z-thermal/trips/$n temperature 2>/dev/null)" -lt "$c" ] ||
				{ echo "tmu110 : $z : point $n autre qu'un passif sous $c" >&2; return 1; }
		done
	done
	[ "$(fdtget -t u "$b" /thermal-zones/big-thermal/trips/big-passif temperature) $(fdtget -t u "$b" /thermal-zones/mid-thermal/trips/mid-passif temperature) $(fdtget -t u "$b" /thermal-zones/g3d-thermal/trips/g3d-passif temperature)" = "83000 83000 88000" ] ||
		{ echo "tmu110 : points passifs changés" >&2; return 1; }
	return 0
}
# <<< tmu
# Fonction rejouée telle quelle par scripts/test-zmodemd-lanceur-b1lte.sh.
# >>> modem
# choix_modem VALEUR PROFIL : affiche 0 (vide ou 0 : pas de module du modem)
# ou 1 (0.5.2, décision de x13alx du 2026-12-12 : zrn-modem-b1lte.ko dans
# OUT/NOM.modules, pour zmodemd de l'image ; profil root seulement, sysdata
# l'étant à ce point) ; code 1 sinon.
choix_modem() {
	local v=${1:-0} p=${2-}
	case $v:$p in
	0:*) echo 0 ;;
	1:root) echo 1 ;;
	1:*) echo "MODEM=1 : profils root et sysdata seulement, pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "MODEM=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# <<< modem
# Fonctions rejouées telles quelles par scripts/test-seance-b1lte.sh.
# >>> essai051
# choix_essai051 VALEUR PROFIL CHG NOM PE FO HO BO RO CA REPOS : affiche 0
# (vide ou 0 : le BOOT de tous les jours) ou 1 (ESSAI051=1 : le BOOT d'essai
# unique de la 0.5.1, docs/seances/boot-unique-051.md ; profil root, zboot.chg=reel,
# nom b1lte-root-051-essai, TOUTES les options d'essai) ; code 1 sinon.
choix_essai051() {
	local v=${1:-0} p=${2-} c=${3-} n=${4-}
	case $v in 0) echo 0; return 0 ;; 1) ;; *) echo "ESSAI051=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;; esac
	[ "$p" = root ] && [ "$c" = reel ] || { echo "ESSAI051=1 : profil root et charge reel seulement (« ${p:0:20} », « ${c:0:20} »)" >&2; return 1; }
	[ "$n" = b1lte-root-051-essai ] || { echo "ESSAI051=1 : nom b1lte-root-051-essai seulement, pas « ${n:0:40} »" >&2; return 1; }
	[ "${*:5}" = "1 1 1 1 1 1 1" ] || { echo "ESSAI051=1 : PERIC, FLASH, HUB, BT, RTC, CAM et REPOS tous à 1 (vu : ${*:5})" >&2; return 1; }
	echo 1
}
# controle_essai051 LIGNE E : E=0, aucun zboot.essai ; E=1, un seul,
# zboot.essai=051, avec zboot.chg=reel, et aucun réglage d'essai qui
# agirait seul (zboot.veille, zboot.chg=afc, bt, micro, codec, dvfs, gov) :
# ils passent par les fichiers de séance ou /etc/ztos.
controle_essai051() {
	local l g
	l=$(tr ' ' '\n' <<<"$1")
	g=$(grep -E '^zboot\.essai' <<<"$l" | tr '\n' ' ')
	case $2:$g in
	0:) return 0 ;;
	'1:zboot.essai=051 ') ;;
	*) echo "ligne de commande : « ${g% } » refusé avec ESSAI051=$2" >&2; return 1 ;;
	esac
	[ "$(grep '^zboot\.chg=' <<<"$l")" = zboot.chg=reel ] || { echo "ESSAI051=1 : zboot.chg=reel, une fois, exigé" >&2; return 1; }
	! grep -E '^zboot\.(veille|bt|micro|codec|dvfs|gov)=' <<<"$l" >&2 || { echo "ESSAI051=1 : réglage d'essai sur la ligne de commande" >&2; return 1; }
}
# <<< essai051
if profil_options "$PROFILE"; then :; else
	case $? in
	2) echo "profil inconnu : $PROFILE (rescue1, rescue2a, rescue2b, rescue2c, acpmread, acpmon, touchboot, ufsro, superro, root, sysdata, verrouram, flashram, flash, recoveryram, recovery)" >&2; exit 2 ;;
	*) echo "$PROFILE : ROOTP, WLAN, GPU ou SON incohérent" >&2; exit 1 ;;
	esac
fi
# sysdata (2026-12-12) : c'est root, à la racine près. Dès ici PROFILE vaut
# root, pour que toutes les règles et tous les contrôles de root s'appliquent
# tels quels (options d'essai, charge, Wi-Fi, GPU, son, IIO, V4L2) ; seul
# SYSDATA fait la différence (pre-root-sysdata.sh, overlay intégré).
# PROFIL_NOM garde le nom demandé.
PROFIL_NOM=$PROFILE
[ -z "$SYSDATA" ] || PROFILE=root
# arguments facultatifs, puis zboot.chg et zboot.gpu, choisis avant toute
# construction
options_supp "${@:3}" || exit 1
CHG=$(choix_chg "$PROFILE" "$ZCHG" "$CHGARG") || exit 1
option_gpu "$PROFILE" "$GPUARG" || exit 1
SW=$(choix_swreset "${SWRESET:-1}") || exit 1
echo "redémarrage : reboot-mode (sans argument : système) ; SWRESET=$SW"
PE=$(choix_peric "${PERIC:-0}" "$PROFILE") || exit 1
if [ "$PE" = 1 ]; then echo "PERIC=1 : BOOT d'essai H2a, pinctrl PERIC0 et PERIC1 actifs, sans consommateur"
else echo "pinctrl PERIC0 et PERIC1 désactivés (PERIC=0)"; fi
HO=$(choix_essai HUB "${HUB:-0}" "$PROFILE" "${HUB_SPI_HZ:-}" "$PE") || exit 1
if [ "$HO" = 1 ]; then echo "HUB=1 : BOOT d'essai du hub (H2b), USI16 à $HUB_SPI_HZ Hz"
else echo "hub absent (HUB=0)"; fi
FO=$(choix_essai FLASH "${FLASH:-0}" "$PROFILE" "${FLASH_I2C_HZ:-}" "$PE") || exit 1
if [ "$FO" = 1 ]; then echo "FLASH=1 : BOOT d'essai du flash (K2, K3), USI10 à $FLASH_I2C_HZ Hz"
else echo "flash absent (FLASH=0)"; fi
CA=$(choix_cam "${CAM:-0}" "$PROFILE" "$PE" "${CAM_I2C_HZ:-}" "${SOCLE_CIS_CLK1:-}") || exit 1
if [ "$CA" = 1 ]; then echo "CAM=1 : BOOT d'essai de la caméra avant (K4), I2C_CAM2 à $CAM_I2C_HZ Hz, CIS_CLK1 $SOCLE_CIS_CLK1, V4L2 et cam-avant-b1lte en modules, dry=1"
else echo "caméra absente (CAM=0)"; fi
CU=$(choix_cam06 "${CAM06:-0}" "$PROFILE" "$PE" "$FO" "${CAM_I2C1_HZ:-}" "${SOCLE_CIS_CLK3:-}") || exit 1
if [ "$CU" = 1 ]; then echo "CAM06=1 : BOOT d'essai de l'ultra grand-angle (0.6), I2C_CAM1 à $CAM_I2C1_HZ Hz, CIS_CLK3 $SOCLE_CIS_CLK3, zcam-s5k-b1lte en module, dry=1"
else echo "ultra grand-angle absent (CAM06=0)"; fi
# rails du S2MPB02 attendus dans le DTB (controle_dtb_rails) : ceux des dtsi inclus
RAILS=
[ "$CA$CU" = 00 ] || RAILS="buck2 ldo4 ldo8 ldo15"
[ "$CA" = 0 ] || RAILS="$RAILS ldo5 ldo6 ldo13 ldo16"
# tables du S5K3P9 (CAM06=1) : faites avant toute construction, depuis setA.h
# de SAM (a412cfa), par mk-s5k-tables.py (empreinte épinglée), jamais Git
if [ "$CU" = 1 ]; then
	SAM=${SAM:-$HOME/src/samsung-ref/k9820}
	command -v python3 >/dev/null || { echo "CAM06=1 : python3 introuvable (mk-s5k-tables.py)" >&2; exit 1; }
	mkdir -p "$WORK"
	git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/cis/fimc-is-cis-3p9-setA.h > "$WORK/s5k3p9-setA.h" ||
		{ echo "CAM06=1 : setA.h du S5K3P9 illisible dans SAM ($SAM, a412cfa)" >&2; exit 1; }
	python3 -I "$ROOT/scripts/mk-s5k-tables.py" "$WORK/s5k3p9-setA.h" "$WORK/s5k3p9-b1lte.bin" ||
		{ echo "CAM06=1 : mk-s5k-tables.py a refusé setA.h" >&2; exit 1; }
fi
BO=$(choix_bt "${BT:-0}" "$PROFILE" "${BT_UART_HZ:-}" "$PE") || exit 1
BV=$(choix_bt_vitesse "$BO" "${BT_MAX_SPEED:-}") || exit 1
if [ "$BO" = 1 ]; then echo "BT=1 : Bluetooth tenu par le noyau (0.5.2), UART_BT à $BT_UART_HZ Hz, lien à $BV bit/s, contrôleur CMGP actif"
else echo "Bluetooth absent (BT=0)"; fi
RO=$(choix_rtc "${RTC:-0}" "$PROFILE") || exit 1
if [ "$RO" = 1 ]; then echo "RTC=1 : BOOT d'essai de la RTC du PMIC (voie B), zrtc-b1lte en module d'essai, mode=dry par défaut"
else echo "RTC du PMIC sans nœud (RTC=0)"; fi
MO=$(choix_max77705 "${MAX77705:-0}" "$PROFILE") || exit 1
if [ "$MO" = 1 ]; then echo "MAX77705=1 : marche 2, le noyau tient le cœur (0x66) et la jauge (0x36) ; chargeur et prise restent aux scripts"
else echo "MAX77705 sans nœud (MAX77705=0) : nos scripts seuls"; fi
VO=$(choix_vibreur "${VIBREUR:-0}" "$PROFILE" "$MO" "$PE") || exit 1
if [ "$VO" = 1 ]; then echo "VIBREUR=1 : marche 3, PWM n°1, gpg1-7, gpp3-1 et nœud haptic ; pwm-samsung et max77693-haptic en modules, chargés par zvib-b1lte seulement"
else echo "vibreur absent (VIBREUR=0)"; fi
MD=$(choix_modem "${MODEM:-0}" "$PROFILE") || exit 1
if [ "$MD" = 1 ]; then echo "MODEM=1 : zrn-modem-b1lte.ko (sim=1 par défaut) dans OUT/NOM.modules, pour zmodemd (arrêté par défaut)"
else echo "modem : pas de module (MODEM=0)"; fi
TM=$(choix_tmu "${TMU:-0}" "$PROFILE") || exit 1
if [ "$TM" = 1 ]; then echo "TMU=1 : notre pilote du TMU (lecture seule) et les cinq zones du SoC, critique 115 °C"
else echo "TMU du SoC sans pilote (TMU=0) : zthermal seul"; fi
# TMU110 (décision de x13alx) : TMU110 vide = 1 avec TMU=1 ; TMU110=0 garde 115 °C
T110=$(choix_tmu110 "${TMU110-}" "$TM") || exit 1
if [ "$T110" = 1 ]; then echo "TMU110=1 : point critique des cinq zones à 110 °C (sous l'arrêt matériel de S-Boot, 113,1 °C)"
elif [ "$TM" = 1 ]; then echo "TMU110=0 : point critique à 115 °C (retour en arrière demandé)"; fi
VE=$(choix_veille "${VEILLE:-}" "$PROFILE" "$NAME") || exit 1
if [ "$VE" = essai ]; then echo "VEILLE=essai : BOOT d'essai de la veille (V2, V3), zboot.veille=essai : le crochet zveille-b1lte écrit vraiment"
else echo "veille : simulation seulement (VEILLE vide, zboot.veille refusé)"; fi
AF=$(choix_afc "${AFC:-}" "$PROFILE" "$NAME" "$CHG" "$VE") || exit 1
if [ "$AF" = afc ]; then
	CHG=afc
	echo "AFC=essai : BOOT d'essai de la charge rapide (A2 à A4), zboot.chg=afc ; sur la racine, rien sans pose-afc.sh, et aucune demande de 9 V avant le « oui » de x13alx dans afc.sh"
else echo "charge rapide : refusée (AFC vide, zboot.chg=afc refusé)"; fi
RE=$(choix_repos "${REPOS:-0}" "$PROFILE") || exit 1
if [ "$RE" = 1 ]; then echo "REPOS=1 : BOOT d'essai des états de repos (C2), zrepos-b1lte en module d'essai, dry=1"
else echo "module de repos absent (REPOS=0)"; fi
E51=$(choix_essai051 "${ESSAI051:-0}" "$PROFILE" "$CHG" "$NAME" "$PE" "$FO" "$HO" "$BO" "$RO" "$CA" "${REPOS:-0}") || exit 1
[ "$E51" = 0 ] || echo "ESSAI051=1 : BOOT d'essai unique (zboot.essai=051) ; rien d'actif sans fichier de séance"
option_decon "$PROFILE" "$DECONARG" || exit 1
if [ "$PROFILE" = rescue1 ]; then OUT=${OUT:-$ROOT/releves/phase2b}; else OUT=${OUT:-$ROOT/releves/phase2d}; fi
echo "profil $PROFILE : mem=${MEM:-0} smp=${SMP:-0} keys=${KEYS:-0} touch=${TOUCH:-0} decon=${DECON:-0} zchg=$CHG ufs=${UFS:-0} wlan=${WLAN:-0} gpu=${GPU:-0} son=${SON:-0}"

export LC_ALL=C ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
SRC=$WORK/linux-$KVER
KOUT=out-b1
mkdir -p "$WORK" "$OUT"

case "$REF" in
/mnt/*/Sauvegardes/*) echo "REF doit être une copie, pas la sauvegarde elle-même" >&2; exit 1 ;;
esac
[ -f "$REF" ] || { echo "REF absent : $REF" >&2; exit 1; }

echo "=== sources du noyau ==="
if [ ! -d "$SRC" ]; then
	sums=$(dirname "$LINUX_TAR")/linux-sha256sums.asc
	(cd "$(dirname "$LINUX_TAR")" && grep " $(basename "$LINUX_TAR")\$" "$sums" | sha256sum -c -)
	tar xf "$LINUX_TAR" -C "$WORK"
fi
python3 -I "$ROOT/scripts/patch-suspend-mpidr.py" "$SRC"
python3 -I "$ROOT/scripts/patch-i2c-exynos5-late-irq.py" "$SRC"
# compteur d'événements du S6SY771 sur 5 bits (sans effet sans nœud tactile ;
# appliqué à tous les profils pour que l'arbre des sources reste le même)
python3 -I "$ROOT/scripts/patch-touch-events.py" "$SRC"
# brcmfmac pour le BCM4375 (beyondx) : appliqués à tous les profils, comme le
# correctif précédent ; sans BRCMFMAC dans la configuration, rien n'est compilé
python3 -I "$ROOT/scripts/patch-brcmfmac-4375.py" "$SRC"
python3 -I "$ROOT/scripts/patch-brcmfmac-ordering.py" "$SRC"
# table pinctrl du 9820 (PERIC0/PERIC1, marche H2 des capteurs, D-C2-1 : P1) :
# tous les profils ; sans nœud samsung,exynos9820-pinctrl activé (ils sont
# « disabled » dans exynos9820.dtsi), rien ne la sonde
python3 -I "$ROOT/scripts/patch-pinctrl-exynos9820.py" "$SRC"
# console série (2026-12-12, défaut relevé par x13alx) : f_acm raccroche ttyGS0
# quand le PC lâche DTR (terminal fermé) ; tous les profils, sans USB_F_ACM
# rien n'est compilé
python3 -I "$ROOT/scripts/patch-acm-dtr-hangup.py" "$SRC"
# cœur de la MAX77705 : la révision 2 de notre puce acceptée, et elle seule
# (marche 2 de la 0.5.2) ; tous les profils : sans nœud maxim,max77705
# (MAX77705=0, recovery), rien ne le sonde
python3 -I "$ROOT/scripts/patch-max77705-rev2.py" "$SRC"
# vibreur de la MAX77705 : rapport cyclique plafonné à 75 %, celui de Samsung
# (marche 3 de la 0.5.2) ; tous les profils : sans nœud
# maxim,max77705-haptic (VIBREUR=0), le pilote n'est même pas compilé
python3 -I "$ROOT/scripts/patch-max77693-haptic-plafond.py" "$SRC"
# chien de garde du SoC au noyau (0.6, ligne 1.5, marche V1 ; shell 12, lot 2 ;
# docs/versions/06-journal-s12.md) : le cluster 0 de l'Exynos 9820 connu du
# pilote s3c2410_wdt (module sur liste noire, chargé seulement par
# zchien-b1lte, avec le témoin /var/lib/ztos/chien.on) ; tous les profils :
# sans nœud ni témoin, rien n'agit
python3 -I "$ROOT/scripts/patch-wdt-exynos9820.py" "$SRC"
# veille légère (0.6, ligne 1.7 ; shell 12, lot 3) : pendant une veille
# s2idle, un cœur sans état ->enter_s2idle gèle son tick en WFI
# (kernel/sched/idle.c) ; né coupé : l'interrupteur
# /sys/module/kernel/parameters/zt_veille vaut 0 au démarrage, zveille le
# pose avec le témoin /var/lib/ztos/veille.on. Aucun pilote cpuidle de plus :
# zrepos-b1lte (C2) se charge comme avant. Tous les profils.
python3 -I "$ROOT/scripts/patch-cpuidle-s2idle.py" "$SRC"
grep -q '^core_param(zt_veille, zt_veille, bool, 0644);$' "$SRC/kernel/sched/idle.c" ||
	{ echo "kernel/sched/idle.c : interrupteur zt_veille absent après le correctif" >&2; exit 1; }
# USI_OPTION écrit entier, 0x2, comme Samsung (décision de x13alx du 2026-12-12,
# docs/versions/052-bluetooth.md 3.11) : tous les profils ; seul un nœud
# « samsung,clkreq-on » le fait jouer, et seul le dtsi du Bluetooth (BT=1) en a
python3 -I "$ROOT/scripts/patch-exynos-usi-option.py" "$SRC"
# lot « BOOT de sécurité » (2026-12-13) : tous les profils, comme les autres ;
# sans leur symbole (BT, ZTOS_EXYNOS9820_TMU) ou sans « #thermal-sensor-cells »
# sur la jauge (MAX77705=0), rien ne change. btbcm : l adresse par défaut du
# BCM4375 (etude-bt-adresse.md 6.B) ; la jauge, capteur d une zone de l arbre
# (etude-surchauffe.md point 3) ; notre pilote du TMU, lecture seule (point 4)
python3 -I "$ROOT/scripts/patch-btbcm-bcm4375.py" "$SRC"
python3 -I "$ROOT/scripts/patch-max17042-thermal.py" "$SRC"
python3 -I "$ROOT/scripts/patch-tmu-exynos9820.py" "$SRC"
# panfrost (ztOS 0.4) : tous les profils, une seule fois ; sans DRM_PANFROST,
# rien n'est compilé
corrige_panfrost "$SRC" "$PANFROST" "$WORK" || exit 1

echo "=== device tree ==="
E=$SRC/arch/arm64/boot/dts/exynos
DTS=exynos9820-beyond1lte.dts
cp "$B1LTE/exynos9820.dtsi" "$B1LTE/$DTS" "$B1LTE"/exynos9820-beyond1lte-*.dtsi "$E/"
printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n' >> "$E/$DTS"
[ -z "$TOUCH" ] || printf '#include "exynos9820-beyond1lte-touch.dtsi"\n' >> "$E/$DTS"
[ -z "$KEYS" ] || printf '#include "exynos9820-beyond1lte-keys.dtsi"\n' >> "$E/$DTS"
[ -z "$DECON" ] || printf '#include "exynos9820-beyond1lte-decon.dtsi"\n' >> "$E/$DTS"
[ -z "$UFS" ] || printf '#include "exynos9820-beyond1lte-ufs.dtsi"\n' >> "$E/$DTS"
[ -z "$WLAN" ] || printf '#include "exynos9820-beyond1lte-pcie.dtsi"\n' >> "$E/$DTS"
[ -z "$GPU" ] || printf '#include "exynos9820-beyond1lte-gpu.dtsi"\n' >> "$E/$DTS"
[ -z "$MEM" ] || printf '\n#include "exynos9820-beyond1lte-mem.dtsi"\n' >> "$E/$DTS"
# 0.6, ligne 1.5, V1 (shell 12, lot 2) : le chien de garde du cluster 0, profil
# root ; son pilote (module) est sur liste noire : le nœud seul ne sonde rien
[ -z "$WLAN" ] || printf '#include "exynos9820-beyond1lte-chien.dtsi"\n' >> "$E/$DTS"
[ "$SW" = 0 ] || printf '#include "exynos9820-beyond1lte-swreset.dtsi"\n' >> "$E/$DTS"
[ "$PE" = 0 ] || printf '#include "exynos9820-beyond1lte-peric.dtsi"\n' >> "$E/$DTS"
[ "$HO" = 0 ] || printf '#define HUB_SPI_HZ %s\n#include "exynos9820-beyond1lte-hub.dtsi"\n' "$HUB_SPI_HZ" >> "$E/$DTS"
[ "$FO" = 0 ] || printf '#define FLASH_I2C_HZ %s\n#include "exynos9820-beyond1lte-flash.dtsi"\n' "$FLASH_I2C_HZ" >> "$E/$DTS"
[ "$CA$CU" = 00 ] || printf '#include "exynos9820-beyond1lte-cam-alims.dtsi"\n' >> "$E/$DTS"
[ "$CA" = 0 ] || printf '#include "exynos9820-beyond1lte-cam-avant-alims.dtsi"\n' >> "$E/$DTS"
[ "$CA" = 0 ] || printf '#define CAM_I2C_HZ %s\n#define SOCLE_CIS_CLK1 %s\n#include "exynos9820-beyond1lte-cam.dtsi"\n' "$CAM_I2C_HZ" "$SOCLE_CIS_CLK1" >> "$E/$DTS"
[ "$CU" = 0 ] || printf '#define CAM_I2C1_HZ %s\n#define SOCLE_CIS_CLK3 %s\n#include "exynos9820-beyond1lte-cam-ugA.dtsi"\n' "$CAM_I2C1_HZ" "$SOCLE_CIS_CLK3" >> "$E/$DTS"
controle_dts_cam "$E" "$DTS" "$CA" "$CU" || exit 1
[ "$BO" = 0 ] || printf '#define BT_UART_HZ %s\n#define BT_MAX_SPEED %s\n#include "exynos9820-beyond1lte-bt.dtsi"\n' "$BT_UART_HZ" "$BV" >> "$E/$DTS"
[ "$RO" = 0 ] || printf '#include "exynos9820-beyond1lte-rtc.dtsi"\n' >> "$E/$DTS"
[ "$MO" = 0 ] || printf '#include "exynos9820-beyond1lte-max77705.dtsi"\n' >> "$E/$DTS"
[ "$VO" = 0 ] || printf '#include "exynos9820-beyond1lte-vibreur.dtsi"\n' >> "$E/$DTS"
[ "$TM" = 0 ] || printf '#include "exynos9820-beyond1lte-tmu.dtsi"\n' >> "$E/$DTS"
[ "$T110" = 0 ] || printf '#include "exynos9820-beyond1lte-tmu-110.dtsi"\n' >> "$E/$DTS"
grep -q 'exynos9820-beyond1lte.dtb' "$E/Makefile" ||
	echo 'dtb-$(CONFIG_ARCH_EXYNOS) += exynos9820-beyond1lte.dtb' >> "$E/Makefile"

echo "=== busybox ==="
BB=$WORK/busybox-arm64
[ -x "$BB" ] || python3 -I "$ROOT/scripts/fetch-busybox.py" "$BB"

echo "=== initramfs ==="
LIST=$WORK/initramfs.list
cat > "$LIST" <<EOF
dir /bin 0755 0 0
dir /dev 0755 0 0
dir /proc 0755 0 0
dir /sys 0755 0 0
dir /run 0755 0 0
dir /tmp 1777 0 0
dir /etc 0755 0 0
dir /newroot 0755 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/null 0666 0 0 c 1 3
nod /dev/kmsg 0600 0 0 c 1 11
file /bin/busybox $BB 0755 0 0
slink /bin/sh busybox 0777 0 0
file /init $B1LTE/initramfs/init 0755 0 0
dir /etc/zboot 0755 0 0
file /etc/zboot/early $B1LTE/wdt-pet.sh 0644 0 0
file /etc/zboot/pre-switch $B1LTE/pre-switch.sh 0644 0 0
file /bin/ztemp $B1LTE/ztemp.sh 0755 0 0
file /bin/zthermal $B1LTE/zthermal.sh 0755 0 0
file /bin/zbatt $B1LTE/zbatt.sh 0755 0 0
file /bin/zcharge $B1LTE/zcharge.sh 0755 0 0
EOF
# rescue1 : zchg absent. rescue2* : zchg-b1lte (valeurs du S10), en simulation
# (zboot.chg=dry, contrôlé plus bas) ; wdt-pet.sh le lance comme /bin/zchg.
# root avec man (0.4.1) ou reel (0.4.5) : /bin/zchg présent, mais wdt-pet.sh
# ne le lance pas (reel : zchg-b1lte.service de l'image, après switch_root).
[ -z "$ZCHG" ] || echo "file /bin/zchg $B1LTE/zchg-b1lte.sh 0755 0 0" >> "$LIST"
# acpmread, acpmon : zacpm-b1lte, lancé à la main seulement (aucun script ne
# l'appelle)
[ -z "$ACPM" ] || echo "file /bin/zacpm-b1lte $B1LTE/zacpm-b1lte.sh 0755 0 0" >> "$LIST"
# touchboot : ztouch-b1lte en /bin/ztouch ; pre-usb.sh le lance s'il existe
[ -z "$ZTOUCH" ] || echo "file /bin/ztouch $B1LTE/ztouch-b1lte.sh 0755 0 0" >> "$LIST"
# ufsro : zufs, lancé à la main seulement (aucun script ne l'appelle ; le
# noyau ne l'appelle, comme helper hotplug, qu'une fois que zufs s'est
# lui-même installé)
[ -z "$UFS" ] || echo "file /bin/zufs $B1LTE/zufs-b1lte.sh 0755 0 0" >> "$LIST"
# superro : zsuper (lecture seule des métadonnées LP), lancé à la main
# seulement (aucun script ne l'appelle)
[ -z "$ZSUPER" ] || echo "file /bin/zsuper $B1LTE/zsuper-b1lte.sh 0755 0 0" >> "$LIST"
# root : pre-root lance « zufs root » avant la recherche de ZR_ARCH
# sysdata (2026-12-12) : pre-root-sysdata.sh (ZR_SYS + ZR_DATA, forme B) à la
# place de pre-root.sh (ZR_ARCH, 0.5.1), sous le même nom
PREROOT_SRC=$B1LTE/pre-root.sh
[ -z "$SYSDATA" ] || PREROOT_SRC=$B1LTE/pre-root-sysdata.sh
[ -z "$ROOTP" ] || echo "file /etc/zboot/pre-root $PREROOT_SRC 0644 0 0" >> "$LIST"
# root : zdecon, lancé par pre-root une fois la racine validée (2026-12-03) ;
# il charge bx-decon, déjà dans l'initramfs avec --decon
[ -z "$ROOTP" ] || echo "file /bin/zdecon $B1LTE/zdecon-b1lte.sh 0755 0 0" >> "$LIST"
# verrouram : zverrou, lancé à la main seulement ; son image ext4 est ajoutée
# avec /lib (plus bas)
if [ -n "$VERROU" ]; then
	echo "file /bin/zverrou $B1LTE/zverrou-b1lte.sh 0755 0 0" >> "$LIST"
	sh "$ROOT/scripts/mkverrou-img.sh" "$WORK/verrou.img.gz"
fi
# flashram, flash : zflash, lancé à la main seulement (aucun script ne
# l'appelle), avec un mot explicite (ram ou ecrire-userdata)
[ -z "$ZFLASH" ] || echo "file /bin/zflash $B1LTE/zflash-b1lte.sh 0755 0 0" >> "$LIST"
# recoveryram (2026-12-12) : zrecovery, le programme de la recovery, compilé
# ici pour le téléphone (statique, arm64, -Werror : aucun avertissement), et
# /etc/zboot/rescue-ui qui le lance « à blanc » à la place du shell de tty0.
# Contrôlés plus bas (profil, binaire, crochet).
if [ -n "$ZREC" ]; then
	ZRB=$WORK/zrecovery-build
	rm -rf "${ZRB:?}"
	make -s -C "$B1LTE/recovery" B="$ZRB" zrecovery CC="${CROSS_COMPILE}gcc" LD="${CROSS_COMPILE}ld" \
		CFLAGS="-std=gnu11 -O2 -static -Wall -Wextra -Werror" > "$WORK/zrecovery-build.log" 2>&1 ||
		{ cat "$WORK/zrecovery-build.log"; echo "recoveryram : zrecovery ne se compile pas" >&2; exit 1; }
	"${CROSS_COMPILE}strip" "$ZRB/zrecovery"
	echo "file /bin/zrecovery $ZRB/zrecovery 0755 0 0" >> "$LIST"
	# recovery (avec l'UFS) : zrecovery-ui.sh (zufs, puis zrecovery) ;
	# recoveryram : zrecovery-ram.sh (zrecovery --sans-stockage seul)
	if [ -n "$ZDATA" ]; then
		echo "file /etc/zboot/rescue-ui $B1LTE/zrecovery-ui.sh 0755 0 0" >> "$LIST"
		# section 15, point 4 : la version du système installé (lecture seule)
		echo "file /bin/zsysver $B1LTE/zsysver-b1lte.sh 0755 0 0" >> "$LIST"
	else
		echo "file /etc/zboot/rescue-ui $B1LTE/zrecovery-ram.sh 0755 0 0" >> "$LIST"
	fi
fi
# recovery (2026-12-12) : zdata (données ZR_DATA), mke2fs statique arm64 (en
# cache hors dépôt, fabriqué par scripts/build-mke2fs-arm64.sh s'il manque)
# et les deux crochets de zrecovery. Contrôlés plus bas.
MKE2FS_BIN=${MKE2FS_BIN:-$HOME/src/mke2fs-1.47.4-arm64/mke2fs}
# recovery 1.2 : zsha256 (empreintes de zflash), construit seulement si ses
# sources ont changé (cache indexé par leur empreinte)
ZSHA256_BIN=${ZSHA256_BIN:-}
if [ -n "$ZDATA" ]; then
	[ -x "$MKE2FS_BIN" ] || bash "$ROOT/scripts/build-mke2fs-arm64.sh" "$MKE2FS_BIN" ||
		{ echo "recovery : mke2fs ne se construit pas" >&2; exit 1; }
	if [ -z "$ZSHA256_BIN" ]; then
		ZSHA256_BIN=$(bash "$ROOT/scripts/build-zsha256-arm64.sh" | tail -n 1 | awk '{print $NF}') ||
			{ echo "recovery : zsha256 ne se construit pas" >&2; exit 1; }
	fi
	[ -x "$ZSHA256_BIN" ] || { echo "recovery : zsha256 absent : $ZSHA256_BIN" >&2; exit 1; }
	cat >> "$LIST" <<EOF
file /bin/zdata $B1LTE/zdata-b1lte.sh 0755 0 0
file /bin/mke2fs $MKE2FS_BIN 0755 0 0
file /bin/zsha256 $ZSHA256_BIN 0755 0 0
dir /etc/zrecovery 0755 0 0
file /etc/zrecovery/reinstall $B1LTE/zrecovery-reinstall.sh 0755 0 0
file /etc/zrecovery/reset $B1LTE/zrecovery-reset.sh 0755 0 0
file /etc/zrecovery/console $B1LTE/zrecovery-console.sh 0755 0 0
file /etc/zrecovery/usb-shell $B1LTE/zrecovery-usb-shell.sh 0755 0 0
file /bin/zboot-ecrire $B1LTE/zboot-ecrire.sh 0755 0 0
EOF
fi
# sysdata (2026-12-12) : e2fsck statique arm64 (en cache hors dépôt, fabriqué
# par scripts/build-e2fsck-arm64.sh s'il manque) et son réglage, pour le
# contrôle des données par pre-root-sysdata.sh. Contrôlés plus bas.
E2FSCK_BIN=${E2FSCK_BIN:-$HOME/src/e2fsck-1.47.4-arm64/e2fsck}
if [ -n "$SYSDATA" ]; then
	[ -x "$E2FSCK_BIN" ] || bash "$ROOT/scripts/build-e2fsck-arm64.sh" "$E2FSCK_BIN" ||
		{ echo "sysdata : e2fsck ne se construit pas" >&2; exit 1; }
	cat >> "$LIST" <<EOF
file /bin/e2fsck $E2FSCK_BIN 0755 0 0
file /etc/zboot/e2fsck.conf $B1LTE/e2fsck-initramfs.conf 0644 0 0
EOF
fi
USB_MODS="phy-exynos5-usbdrd.ko dwc3.ko dwc3-exynos.ko"
ALL_MODS="$USB_MODS i2c-exynos5.ko"
MOD_SRCS="drivers/phy/samsung/phy-exynos5-usbdrd.ko drivers/usb/dwc3/dwc3.ko drivers/usb/dwc3/dwc3-exynos.ko drivers/i2c/busses/i2c-exynos5.ko"

echo "=== configuration ==="
cd "$SRC"
[ -f $KOUT/.config ] || make -s O=$KOUT defconfig
cfg() { ./scripts/config --file $KOUT/.config "$@"; }
# mêmes retraits que beyondx
for sym in ARCH_ACTIONS ARCH_AIROHA ARCH_SUNXI ARCH_ALPINE ARCH_APPLE ARCH_BCM \
	ARCH_BCM2835 ARCH_BCMBCA ARCH_BRCMSTB ARCH_BERLIN ARCH_BLAIZE ARCH_EXYNOSAUTOV9 \
	ARCH_SPARX5 ARCH_K3 ARCH_LG1K ARCH_HISI ARCH_KEEMBAY ARCH_MEDIATEK ARCH_MESON \
	ARCH_MVEBU ARCH_MXC ARCH_LAYERSCAPE ARCH_MA35 ARCH_NPCM ARCH_NXP ARCH_QCOM \
	ARCH_REALTEK ARCH_RENESAS ARCH_ROCKCHIP ARCH_S32 ARCH_SEATTLE ARCH_INTEL_SOCFPGA \
	ARCH_STM32 ARCH_SYNQUACER ARCH_TEGRA ARCH_TESLA_FSD ARCH_SPRD ARCH_THUNDER \
	ARCH_THUNDER2 ARCH_UNIPHIER ARCH_VEXPRESS ARCH_VISCONTI ARCH_XGENE ARCH_ZYNQMP \
	ARCH_SOPHGO ARCH_STM32MP ARCH_MMP ARCH_WPCM450 ARCH_VT8500 \
	SOUND SND MEDIA_SUPPORT PCI PCIE_DW ACPI EFI NUMA XEN KVM VIRTUALIZATION \
	VIRTIO_MENU INFINIBAND RDMA_RXE MTD ATA MD NVME_CORE SCSI_LOWLEVEL \
	ETHERNET WLAN WWAN USB_NET_DRIVERS PHYLIB NET_VENDOR_SAMSUNG \
	INPUT_JOYSTICK INPUT_TABLET INPUT_MISC \
	HID_SUPPORT IIO HWMON W1 FUSION FIREWIRE MACINTOSH_DRIVERS \
	BT CAN NFC WIRELESS RFKILL \
	BTRFS_FS XFS_FS F2FS_FS GFS2_FS OCFS2_FS JFS_FS NTFS3_FS EROFS_FS SQUASHFS \
	NFS_FS NFSD CIFS CEPH_FS 9P_FS CODA_FS AFS_FS ORANGEFS_FS \
	DRM_AMDGPU DRM_NOUVEAU DRM_I915 DRM_RADEON DRM_MSM DRM_ETNAVIV DRM_ROCKCHIP \
	DRM_MEDIATEK DRM_TEGRA DRM_VC4 DRM_SUN4I DRM_ARM DRM_KOMEDA DRM_HDLCD DRM_MALI_DISPLAY \
	DRM_PL111 DRM_RCAR_DU DRM_IMX DRM_MXSFB DRM_MESON DRM_TIDSS DRM_VIRTIO_GPU \
	DRM_LIMA DRM_V3D DRM_EXYNOS DRM_TVE200 DRM_LOGICVC DRM_SSD130X \
	DRM_PANEL_BRIDGE DRM_DISPLAY_DP_HELPER DRM_DP_AUX_CHARDEV \
	STAGING COMEDI GREYBUS FPGA MAILBOX_TEST TEE OPTEE \
	SERIAL_8250 I2C_MUX SPI_MEM MTD_SPI_NOR \
	COMPAT DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT FTRACE STACK_TRACER \
	SECURITY_SELINUX SECURITY_APPARMOR SECURITY_SMACK SECURITY_TOMOYO \
	NET_SCHED NET_CLS_ACT IP_VS BRIDGE VLAN_8021Q \
	TYPEC WATCHDOG_NOWAYOUT \
	USB_G_SERIAL RANDOMIZE_BASE ARM64_VA_BITS_52 ARM64_PA_BITS_52 \
	PSTORE_PMSG PSTORE_COMPRESS STRICT_DEVMEM SCSI_UFS_CRYPTO; do
	cfg --disable "$sym"
done
make -s O=$KOUT olddefconfig
# mêmes ajouts que beyondx, à l'identique ; le stockage est retiré juste après
for sym in BLK_DEV_INITRD DRM DRM_EXYNOS_BOOTFB DRM_FBDEV_EMULATION \
	FRAMEBUFFER_CONSOLE FRAMEBUFFER_CONSOLE_DETECT_PRIMARY SYSFB_SIMPLEFB \
	ARCH_EXYNOS PINCTRL_EXYNOS KEYBOARD_GPIO INPUT_EVDEV EXYNOS_PMU EXYNOS_PM_DOMAINS \
	DMA_CMA SCSI BLK_DEV_SD SCSI_UFSHCD SCSI_UFSHCD_PLATFORM SCSI_UFS_EXYNOS9810 \
	USB_GADGET USB_LIBCOMPOSITE USB_U_SERIAL USB_U_ETHER USB_F_ACM USB_F_NCM USB_F_ECM \
	USB_F_RNDIS USB_F_MASS_STORAGE USB_CONFIGFS USB_CONFIGFS_SERIAL USB_CONFIGFS_ACM \
	USB_CONFIGFS_NCM USB_CONFIGFS_ECM USB_CONFIGFS_RNDIS USB_CONFIGFS_MASS_STORAGE \
	USB_CONFIGFS_F_FS USB_DWC3 USB_DWC3_GADGET GENERIC_PHY PHY_EXYNOS5_USBDRD \
	I2C I2C_CHARDEV I2C_EXYNOS5 INPUT_TOUCHSCREEN TOUCHSCREEN_S6SY761 \
	MFD_MAX77705 MFD_SIMPLE_MFD_I2C CHARGER_MAX77705 BATTERY_MAX1720X BATTERY_MAX17042 \
	POWER_SUPPLY REGMAP_I2C REGMAP_IRQ EXT4_FS TMPFS DEVTMPFS DEVTMPFS_MOUNT \
	PSTORE PSTORE_RAM PSTORE_CONSOLE MAGIC_SYSRQ DEVMEM \
	POWER_RESET_SYSCON POWER_RESET_SYSCON_POWEROFF SYSCON_REBOOT_MODE \
	WATCHDOG WATCHDOG_SYSFS S3C2410_WATCHDOG ARM64_VA_BITS_48 ARM64_PA_BITS_48 \
	UCLAMP_TASK CMDLINE_FORCE \
	NETFILTER CGROUPS NAMESPACES FHANDLE AUTOFS_FS SECCOMP INOTIFY_USER SIGNALFD \
	SECURITY_LANDLOCK \
	TIMERFD EPOLL UNIX INET IPV6 PACKET TUN ZRAM FUSE_FS; do
	cfg --enable "$sym"
done
cfg --enable DRM_SIMPLEDRM
cfg --enable PSTORE_PMSG
# 0.6, ligne 1.5, V1 (shell 12, lot 2) : le pilote du chien de garde en module,
# pour qu'il ne sonde qu'avec le témoin (intégré, sa sonde ARRÊTERAIT le chien
# de garde d'uniLoader au démarrage : tmr_atboot=0 par défaut)
cfg --module S3C2410_WATCHDOG
cfg --module USB_DWC3
cfg --module USB_DWC3_EXYNOS
cfg --module PHY_EXYNOS5_USBDRD
cfg --module I2C_EXYNOS5
cfg --enable FONTS
cfg --keep-case --enable FONT_TER16x32
cfg --disable CPU_FREQ
# root : panfrost en module (gpu-sched suit) ; son gouverneur devfreq intégré
# (sans table OPP, devfreq reste absent, mais panfrost le demande en softdep).
# Ailleurs : pas de panfrost.
if [ -n "$GPU" ]; then
	cfg --module DRM_PANFROST
	cfg --enable DEVFREQ_GOV_SIMPLE_ONDEMAND
else
	cfg --disable DRM_PANFROST
fi
# AUCUN accès au stockage : ni SCSI (donc ni UFS ni sd), ni MMC/SD, ni USB
# de masse (hôte ou gadget)
for sym in SCSI MMC BLK_DEV_SD SCSI_UFSHCD USB_STORAGE USB_F_MASS_STORAGE \
	USB_CONFIGFS_MASS_STORAGE USB_MASS_STORAGE USB_G_ACM_MS USB_G_MULTI \
	USB_CDC_COMPOSITE USB_G_NOKIA; do
	cfg --disable "$sym"
done
# ufsro : l'UFS interne, en lecture seule. ufshcd et sd intégrés (l'hôte
# lui-même est le module externe kernel/beyond1lte/ufs), EROFS (vendor
# d'Evolution X), UEVENT_HELPER (protection de zufs). Aucun accès brut :
# ni sg, ni bsg, ni ufs-bsg ; ni CD, ni bande ; pas d'autre hôte UFS.
# Les autres profils désactivent UEVENT_HELPER explicitement : le .config
# est conservé d'une construction à l'autre et ce symbole n'est pas dans
# les retraits.
if [ -n "$UFS" ]; then
	for sym in SCSI BLK_DEV_SD SCSI_UFSHCD SCSI_UFSHCD_PLATFORM EROFS_FS \
		UEVENT_HELPER BLK_DEV_LOOP; do
		cfg --enable "$sym"
	done
	cfg --set-str UEVENT_HELPER_PATH ""
	# root : DeviceAllow des slices de la racine (programme BPF de cgroups v2)
	[ -z "$ROOTP" ] || { cfg --enable BPF_SYSCALL; cfg --enable CGROUP_BPF; }
	for sym in CHR_DEV_SG BLK_DEV_BSG SCSI_UFS_BSG BLK_DEV_SR CHR_DEV_ST \
		SCSI_LOWLEVEL SCSI_UFS_EXYNOS SCSI_UFS_CRYPTO SCSI_UFS_HPB \
		SCSI_UFS_FAULT_INJECTION SCSI_UFS_HWMON SCSI_UFSHCD_PCI \
		SCSI_UFS_DWC_TC_PLATFORM SCSI_UFS_CDNS_PLATFORM SCSI_UFS_HISI \
		SCSI_UFS_RENESAS SCSI_UFS_TI_J721E SCSI_UFS_MEDIATEK SCSI_UFS_QCOM \
		SCSI_UFS_SPRD SCSI_UFS_ROCKCHIP SCSI_UFS_AMD_VERSAL2 SCSI_SCAN_ASYNC; do
		cfg --disable "$sym"
	done
else
	cfg --disable UEVENT_HELPER
	# décodeur MicroLZMA : sélectionné par EROFS_FS_ZIP_LZMA (ufsro) et resté
	# dans le .config conservé (relevé le 2026-11-22 sur b1-touchboot)
	cfg --disable XZ_DEC_MICROLZMA
fi
# sysdata (2026-12-12, forme B) : overlay intégré, pour /etc (couche
# d'écriture limitée aux réglages, montée par l'initramfs avant tout module) ;
# EROFS l'est déjà par UFS (le système, ZR_SYS). Les autres profils gardent
# overlay en module, comme le defconfig l'a toujours donné (le .config est
# conservé d'une construction à l'autre : remis explicitement).
if [ -n "$SYSDATA" ]; then
	cfg --enable OVERLAY_FS
else
	cfg --module OVERLAY_FS
fi
# root : le Wi-Fi comme beyondx (build-boot.sh --wlan) : PCI intégré
# (PCI_EXYNOS=m seulement pour tirer le cœur DesignWare), l'hôte, cfg80211
# et brcmfmac en modules. Ailleurs, PCI, WLAN et WIRELESS sont dans les
# retraits du début : tout ce qui en dépend disparaît avec olddefconfig.
if [ -n "$WLAN" ]; then
	cfg --enable PCI
	cfg --enable PCI_MSI
	cfg --module PCI_EXYNOS
	cfg --enable WIRELESS
	cfg --module CFG80211
	cfg --enable WLAN
	cfg --enable WLAN_VENDOR_BROADCOM
	cfg --module BRCMUTIL
	cfg --module BRCMFMAC
	cfg --enable BRCMFMAC_PCIE
fi
# root : IPsec de l'IMS pour la VoLTE (ztOS 0.4.1, décision de x13alx du
# 2026-11-26 ; docs/etudes/etude-volte.md, sous le tableau 5.1) : ip xfrm
# (XFRM_USER), ESP en IPv4 et en IPv6, chiffrement nul (ecb(cipher_null)).
# HMAC-MD5, HMAC-SHA1, AES-CBC et AUTHENC sont déjà en modules ; XFRM_ALGO,
# XFRM_ESP et SEQIV suivent. Contrôlé plus bas (IPSEC_IMS).
IPSEC_IMS="XFRM_USER INET_ESP INET6_ESP CRYPTO_NULL"
if [ -n "$ROOTP" ]; then
	for sym in $IPSEC_IMS; do
		cfg --module "$sym"
	done
fi
cfg --set-str EXTRA_FIRMWARE ""
cfg --set-str INITRAMFS_SOURCE "$LIST"
# CMA : 256 Mio (2026-12-03, docs/etudes/etude-cadence.md 8.9 ; 128 jusque-là). Sous
# 4 Gio, 0x99000000-0xbaafffff (539 Mio) est libre d'un seul tenant ; la CMA
# libre reste prêtée au système. CMA_DEBUGFS : /sys/kernel/debug/cma/*/used,
# les pages vraiment allouées (8.8). Contrôlé plus bas.
cfg --set-val CMA_SIZE_MBYTES 256
cfg --enable CMA_DEBUGFS
# un seul nom pour tous les profils (ztOS 0.4) : -ztos<version>-beyond1lte ;
# pas de « + » ajouté d'après git
cfg --set-str LOCALVERSION "$ZTOS_KSUFFIX"
cfg --disable LOCALVERSION_AUTO
MAXCPUS=" maxcpus=1"
[ -z "$SMP" ] || MAXCPUS=	# --smp : les 8 cœurs au démarrage (voir docs/historique/phase2d.md)
# CHG : choisi plus haut par choix_chg (off, dry, ou man pour root)
RESCUE=" zboot.rescue=1"
[ -z "$ROOTP" ] || RESCUE=	# root : init va jusqu'à pre-root et ZR_ARCH
CMDLINE="console=tty0 fbcon=font:TER16x32 loglevel=8 panic=0 keep_bootcon$MAXCPUS clk_ignore_unused pd_ignore_unused$RESCUE zboot.wdt=pet zboot.muic=usb zboot.chg=$CHG"
[ -z "$ACPM" ] || CMDLINE="$CMDLINE zboot.acpm=$ACPM"
[ -z "$GPUOFF" ] || CMDLINE="$CMDLINE $GPUOFF"	# ztOS 0.4.1 : image de secours sans GPU
[ -z "$DECONOFF" ] || CMDLINE="$CMDLINE $DECONOFF"	# 2026-12-03 : secours, écran à simpledrm
[ -z "$VE" ] || CMDLINE="$CMDLINE zboot.veille=$VE"	# 0.5 : BOOT d'essai de la veille (VEILLE=essai)
[ "$E51" = 0 ] || CMDLINE="$CMDLINE zboot.essai=051"	# BOOT d'essai unique : un repère, n'active rien seul
# USI10=off (2026-12-07) : zboot.usi10=off, la coupure de flash_i2c() de
# pre-usb.sh (SW_CONF et USI_CON du bus du S2MPB02 laissés comme S-Boot les
# laisse). Profil root seulement ; rien d'autre n'est admis.
case ${USI10:-} in
'') ;;
off) [ "$PROFILE" = root ] || { echo "USI10=off : profil root seulement" >&2; exit 1; }
	CMDLINE="$CMDLINE zboot.usi10=off" ;;
*) echo "USI10=${USI10:0:20} refusé (vide, ou off)" >&2; exit 1 ;;
esac
controle_essai051 "$CMDLINE" "$E51" || exit 1
cfg --set-str CMDLINE "$CMDLINE"
# TMU=1 (lot « BOOT de sécurité » du 2026-12-13, etude-surchauffe.md point 4) :
# notre pilote du TMU, intégré (les zones existent avant tout module) ;
# sinon retiré (le .config est gardé d une construction à l autre). Délai de
# l arrêt forcé après un point critique : 30 s, tous les profils (0 avant :
# pas d arrêt forcé si l arrêt propre n aboutit pas ; décision de x13alx :
# « non nul »).
if [ "$TM" = 1 ]; then cfg --enable ZTOS_EXYNOS9820_TMU; else cfg --disable ZTOS_EXYNOS9820_TMU; fi
cfg --set-val THERMAL_EMERGENCY_POWEROFF_DELAY_MS 30000
# rescue2* : le noyau ignore le ramdisk vide d'uniLoader (plus de message
# « Initramfs unpacking failed »)
if [ "$PROFILE" = rescue1 ]; then cfg --disable INITRAMFS_FORCE; else cfg --enable INITRAMFS_FORCE; fi
make -s O=$KOUT olddefconfig
# root : le cœur du son en modules (ztOS 0.4), ajouté EN DERNIER à la
# configuration finie du profil, comme audio/beyondx/build.sh (b05e159)
# l.17-27 : SND_DUMMY seulement pour tirer SND_PCM (il n'est ni construit ni
# installé), SND_SOC et le reste coupés. Ailleurs, SOUND et SND sont dans les
# retraits du début. Refus si une option intégrée (=y) hors SND_ change.
if [ -n "$SON" ]; then
	grep '=y$' $KOUT/.config | sort > "$WORK/config-sans-son.y"
	cfg --module SOUND --module SND --module SND_DUMMY --enable SND_DRIVERS --module I2C_ALGOBIT
	for sym in SND_SOC SND_USB SND_HRTIMER SND_ALOOP SND_OSSEMUL SND_SEQUENCER SND_PCI SND_HDA \
		SND_SPI SND_ARM SND_VIRTIO; do
		cfg --disable "$sym"
	done
	make -s O=$KOUT olddefconfig
	bad=$(diff "$WORK/config-sans-son.y" <(grep '=y$' $KOUT/.config | sort) | grep '^[<>]' | grep -v '^> CONFIG_SND_' || true)
	[ -z "$bad" ] || { echo "root : le son change des options intégrées hors SND_ :" >&2; echo "$bad" >&2; exit 1; }
fi
# IIO et V4L2 (ztOS 0.5, décision de x13alx à l'intégration du lot) : dans la
# configuration de tous les jours du profil root, en modules, pour que les
# BOOT d'essai HUB=1 et CAM=1 se construisent ensuite en incrémental (même
# configuration, même vmlinux). Rien ne les charge : aucun dans l'initramfs ni
# dans OUT/NOM.modules hors des options, aucun nœud du DT sans elles.
# IIO (root, ztOS 0.5) : le cœur IIO en modules, ajouté après le son, de la
# même façon (IIO, retiré au début, remis en module ; IIO_BUFFER et
# IIO_TRIGGER vont dans industrialio.ko). SPI et SPI_S3C64XX sont déjà
# intégrés. Refus si une option hors IIO change, intégrée, en module ou valeur.
if [ "$PROFILE" = root ]; then
	grep '^CONFIG_' $KOUT/.config | sort > "$WORK/config-sans-iio"
	cfg --module IIO --enable IIO_BUFFER --module IIO_TRIGGERED_BUFFER --module IIO_KFIFO_BUF
	make -s O=$KOUT olddefconfig
	bad=$(diff "$WORK/config-sans-iio" <(grep '^CONFIG_' $KOUT/.config | sort) | grep '^[<>]' | grep -v '^[<>] CONFIG_IIO' || true)
	[ -z "$bad" ] || { echo "root : IIO change des options hors IIO :" >&2; echo "$bad" >&2; exit 1; }
fi
# V4L2 (root, ztOS 0.5 ; écrit pour la marche K4) : en modules, après IIO, de
# la même façon : MEDIA_SUPPORT (retiré au début) remis en module, filtre actif,
# caméras seulement ; ni capteur (le 3J1 n'a pas de pilote principal), ni
# sélection automatique (elle tirerait I2C_MUX), ni USB, PCI, TV, radio,
# plateforme, essai ; ni le récepteur IR I2C ni les objectifs (VIDEO_IR_I2C,
# VIDEO_CAMERA_LENS : actifs par défaut). Refus si une option intégrée (=y)
# hors MEDIA_, VIDEO_, V4L2_ change.
if [ "$PROFILE" = root ]; then
	grep '=y$' $KOUT/.config | sort > "$WORK/config-sans-cam.y"
	cfg --module MEDIA_SUPPORT --enable MEDIA_SUPPORT_FILTER --enable MEDIA_CAMERA_SUPPORT \
		--module VIDEO_DEV --enable MEDIA_CONTROLLER --enable VIDEO_CAMERA_SENSOR
	for sym in MEDIA_SUBDRV_AUTOSELECT MEDIA_ANALOG_TV_SUPPORT MEDIA_DIGITAL_TV_SUPPORT MEDIA_RADIO_SUPPORT \
		MEDIA_SDR_SUPPORT MEDIA_PLATFORM_SUPPORT MEDIA_TEST_SUPPORT MEDIA_USB_SUPPORT MEDIA_PCI_SUPPORT \
		VIDEO_IR_I2C VIDEO_CAMERA_LENS; do
		cfg --disable "$sym"
	done
	make -s O=$KOUT olddefconfig
	bad=$(diff "$WORK/config-sans-cam.y" <(grep '=y$' $KOUT/.config | sort) | grep '^[<>]' | grep -vE '^> CONFIG_(MEDIA|VIDEO|V4L2)_' || true)
	[ -z "$bad" ] || { echo "root : V4L2 change des options intégrées hors MEDIA_, VIDEO_, V4L2_ :" >&2; echo "$bad" >&2; exit 1; }
fi
# BT=1 (ztOS 0.5) : le Bluetooth en modules, ajouté après le son, de la même
# façon : BT (retiré au début) remis en module, hci_uart avec le protocole bcm
# (btbcm suit). Ni USB, ni SDIO, ni autre protocole, ni HIDP.
# 0.5.3 (BOOT #112, décision de x13alx) : RFCOMM (avec son tty) et BNEP en
# modules, pour bluetoothd (HFP par RFCOMM ; « socket(STREAM, RFCOMM):
# Protocol not supported », « kernel lacks bnep-protocol support ») ; SCO
# (HFP) et L2CAP (A2DP, AVRCP) sont dans le cœur. uinput (AVRCP) : après le
# vibreur, plus bas.
# Refus si une option intégrée (=y) hors BT_ change.
if [ "$BO" = 1 ]; then
	grep '=y$' $KOUT/.config | sort > "$WORK/config-sans-bt.y"
	cfg --module BT --module BT_HCIUART --enable BT_HCIUART_BCM --module BT_BCM \
		--module BT_RFCOMM --enable BT_RFCOMM_TTY --module BT_BNEP
	for sym in BT_HCIBTUSB BT_HCIBTSDIO BT_HCIUART_NOKIA BT_HCIUART_LL BT_HCIUART_3WIRE BT_HCIUART_INTEL \
		BT_HCIUART_RTL BT_HCIUART_QCA BT_HCIUART_AG6XX BT_HCIUART_MRVL BT_HCIUART_AML BT_HCIBCM203X \
		BT_HCIBPA10X BT_HCIBFUSB BT_HCIVHCI BT_MRVL BT_MTKSDIO BT_MTKUART BT_QCOMSMD BT_VIRTIO BT_NXPUART \
		BT_HIDP BT_6LOWPAN BT_LEDS BT_DEBUGFS BT_SELFTEST BT_FEATURE_DEBUG; do
		cfg --disable "$sym"
	done
	make -s O=$KOUT olddefconfig
	bad=$(diff "$WORK/config-sans-bt.y" <(grep '=y$' $KOUT/.config | sort) | grep '^[<>]' | grep -v '^> CONFIG_BT_' || true)
	[ -z "$bad" ] || { echo "root : le Bluetooth change des options intégrées hors BT_ :" >&2; echo "$bad" >&2; exit 1; }
fi
# VIBREUR=1 (0.5.2, marche 3) : INPUT_MISC (retiré au début) remis, le seul
# pilote max77693-haptic en module (ff-memless suit, déjà =m), et le PWM du
# SoC passé de =y à =m : sans nœud pwm il ne sert à rien, avec le nœud il ne
# doit être sondé que par zvib-b1lte (coupure au démarrage). Refus si une
# option intégrée change hors INPUT_MISC et PWM_SAMSUNG, ou si un autre
# module que ces deux-là apparaît. Sans VIBREUR=1 : PWM_SAMSUNG intégré,
# comme la configuration de départ (le .config est gardé d'une construction
# à l'autre : il faut le remettre).
if [ "$VO" = 1 ]; then
	grep '=y$' $KOUT/.config | sort > "$WORK/config-sans-vib.y"
	grep '=m$' $KOUT/.config | sort > "$WORK/config-sans-vib.m"
	cfg --enable INPUT_MISC
	make -s O=$KOUT olddefconfig
	for sym in $(sed -n '/^menuconfig INPUT_MISC$/,/^endif$/s/^config \(INPUT_[A-Z0-9_]*\)$/\1/p' "$SRC/drivers/input/misc/Kconfig"); do
		cfg --disable "$sym"
	done
	cfg --module INPUT_MAX77693_HAPTIC --module PWM_SAMSUNG
	make -s O=$KOUT olddefconfig
	bad=$(diff "$WORK/config-sans-vib.y" <(grep '=y$' $KOUT/.config | sort) | grep '^[<>]' |
		grep -vxE '> CONFIG_INPUT_MISC=y|< CONFIG_PWM_SAMSUNG=y' || true)
	[ -z "$bad" ] || { echo "root : le vibreur change des options intégrées hors INPUT_MISC et PWM_SAMSUNG :" >&2; echo "$bad" >&2; exit 1; }
	bad=$(diff "$WORK/config-sans-vib.m" <(grep '=m$' $KOUT/.config | sort) | grep '^[<>]' |
		grep -vxE '> CONFIG_INPUT_MAX77693_HAPTIC=m|> CONFIG_PWM_SAMSUNG=m' || true)
	[ -z "$bad" ] || { echo "root : le vibreur change des modules hors max77693-haptic et pwm-samsung :" >&2; echo "$bad" >&2; exit 1; }
	# le minuteur samsung_pwm_timer prendrait le même bloc au démarrage, sans
	# coupure possible (il ne reconnaît pas exynos4210-pwm, mais on ne
	# s'appuie pas là-dessus)
	! grep -q '^CONFIG_CLKSRC_SAMSUNG_PWM=y$' $KOUT/.config ||
		{ echo "root : CLKSRC_SAMSUNG_PWM intégré, il tiendrait le PWM du vibreur au démarrage" >&2; exit 1; }
else
	cfg --enable PWM_SAMSUNG
	make -s O=$KOUT olddefconfig
fi
# BT=1, 0.5.3 (BOOT #112) : uinput en module, pour AVRCP (bluetoothd :
# « failed to create uinput »). Il est dans le menu INPUT_MISC, que le
# vibreur vide : d'où sa place ici, et VIBREUR=1 demandé. Refus si une option
# intégrée change, ou si un autre module qu'uinput apparaît.
if [ "$BO" = 1 ]; then
	grep -qx 'CONFIG_INPUT_MISC=y' $KOUT/.config || { echo "BT=1 : uinput demande INPUT_MISC (VIBREUR=1)" >&2; exit 1; }
	grep '=y$' $KOUT/.config | sort > "$WORK/config-sans-uinput.y"
	grep '=m$' $KOUT/.config | sort > "$WORK/config-sans-uinput.m"
	cfg --module INPUT_UINPUT
	make -s O=$KOUT olddefconfig
	bad=$(diff "$WORK/config-sans-uinput.y" <(grep '=y$' $KOUT/.config | sort) | grep '^[<>]' || true)
	[ -z "$bad" ] || { echo "BT=1 : uinput change des options intégrées :" >&2; echo "$bad" >&2; exit 1; }
	bad=$(diff "$WORK/config-sans-uinput.m" <(grep '=m$' $KOUT/.config | sort) | grep '^[<>]' |
		grep -vx '> CONFIG_INPUT_UINPUT=m' || true)
	[ -z "$bad" ] || { echo "BT=1 : uinput change des modules hors uinput :" >&2; echo "$bad" >&2; exit 1; }
fi
# BINDER=1 (décision de x13alx, 2026-12-07, docs/etudes/etude-modem.md 16) : binder
# d'Android dans le noyau, pour le servicemanager dont la RIL de Samsung a
# besoin (voie V2). Trois options, intégrées (binder n'existe pas en module) :
#   ANDROID_BINDER_IPC      le pilote ;
#   ANDROID_BINDERFS        ses périphériques par un montage binderfs, dans la
#                           racine Android de zmodem-b1lte seulement ;
#   ANDROID_BINDER_DEVICES  « binder,hwbinder,vndbinder », les trois noms
#                           d'Android (créés à chaque montage de binderfs).
# Aucune structure du noyau n'en dépend dans cet arbre (aucun « #ifdef
# CONFIG_ANDROID_BINDER » hors de drivers/android) et MODVERSIONS est absent :
# les modules déjà construits pour ce KREL restent chargeables.
# Refus si une option intégrée (=y) hors ANDROID_BINDER change.
case ${BINDER:-0} in
# 0 (2026-12-12) : binder remis hors du noyau explicitement. Le .config est
# conservé d'une construction à l'autre : après un BOOT d'essai BINDER=1
# (2026-12-11), un BOOT de tous les jours le gardait.
0)	cfg --disable ANDROID_BINDER_IPC --disable ANDROID_BINDERFS ;;
1)	[ "$PROFILE" = root ] || { echo "BINDER=1 : profil root seulement" >&2; exit 1; }
	grep '=y$' $KOUT/.config | sort > "$WORK/config-sans-binder.y"
	cfg --enable ANDROID_BINDER_IPC --enable ANDROID_BINDERFS --set-str ANDROID_BINDER_DEVICES "binder,hwbinder,vndbinder" \
		--disable ANDROID_BINDER_IPC_SELFTEST --disable ANDROID_BINDER_IPC_RUST
	make -s O=$KOUT olddefconfig
	bad=$(diff "$WORK/config-sans-binder.y" <(grep '=y$' $KOUT/.config | sort) | grep '^[<>]' | grep -v '^> CONFIG_ANDROID_BINDER' || true)
	[ -z "$bad" ] || { echo "root : binder change des options intégrées hors ANDROID_BINDER :" >&2; echo "$bad" >&2; exit 1; }
	grep -qx 'CONFIG_ANDROID_BINDER_IPC=y' $KOUT/.config && grep -qx 'CONFIG_ANDROID_BINDERFS=y' $KOUT/.config &&
		grep -qx 'CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"' $KOUT/.config ||
		{ echo "root : BINDER=1 mais binder absent de la configuration" >&2; exit 1; }
	grep -q '^CONFIG_MODVERSIONS=y' $KOUT/.config && { echo "root : MODVERSIONS actif : les modules de la racine ne se chargeraient plus" >&2; exit 1; }
	echo "BINDER=1 : binder et binderfs intégrés (binder, hwbinder, vndbinder)" ;;
*) echo "BINDER=${BINDER:0:20} refusé (0 ou 1)" >&2; exit 1 ;;
esac
# contrôles du profil
if [ -n "$ZCHG" ]; then
	case " $CMDLINE " in
	*" zboot.chg=dry "*) ;;
	*" zboot.chg=man "*|*" zboot.chg=reel "*) [ "$PROFILE" = root ] || { echo "zboot.chg=man ou reel hors du profil root" >&2; exit 1; } ;;
	*" zboot.chg=afc "*) [ "$PROFILE" = root ] && [ "$AF" = afc ] || { echo "zboot.chg=afc hors du profil root ou sans AFC=essai" >&2; exit 1; } ;;
	*) echo "zchg-b1lte sans zboot.chg=dry, man, reel ni afc" >&2; exit 1 ;;
	esac
	# un seul zboot.chg sur la ligne de commande
	[ "$(tr ' ' '\n' <<<"$CMDLINE" | grep -c '^zboot\.chg=')" = 1 ] || { echo "zboot.chg en double" >&2; exit 1; }
	grep -q '^CONFIG_INITRAMFS_FORCE=y' $KOUT/.config || { echo "INITRAMFS_FORCE absent" >&2; exit 1; }
fi
case " $CMDLINE " in *" zboot.chg=on "*) echo "zboot.chg=on interdit" >&2; exit 1 ;; esac
# ztOS 0.5 : zboot.chg=afc seulement avec AFC=essai (BOOT d'essai des
# marches A2 à A4, décision de x13alx du 2026-12-06), sinon interdit
controle_afc_cmdline "$CMDLINE" "$AF" || exit 1
# ztOS 0.5 : crochet de veille (zveille-b1lte, etude-veille V1) en simulation
# dans les BOOT de tous les jours ; zboot.veille=essai seulement avec
# VEILLE=essai (BOOT d'essai de V2 et V3, accord de x13alx du 2026-12-06)
controle_veille_cmdline "$CMDLINE" "$VE" || exit 1
# zboot.acpm=on : profils acpmon (accord de x13alx, 2026-11-21), touchboot et
# root (2026-11-22), recoveryram et recovery (2026-12-12, tactile de la
# recovery) seulement
case " $CMDLINE " in *" zboot.acpm=on "*)
	case "$PROFILE" in acpmon|touchboot|root|recoveryram|recovery) ;;
	*) echo "zboot.acpm=on interdit hors des profils acpmon, touchboot, root, recoveryram et recovery" >&2; exit 1 ;; esac ;;
esac
# zboot.rescue=1 : partout sauf dans root, le seul profil qui monte une racine
case " $CMDLINE " in
*" zboot.rescue=1 "*) [ -z "$ROOTP" ] || { echo "$PROFILE : zboot.rescue=1 present" >&2; exit 1; } ;;
*) [ -n "$ROOTP" ] || { echo "$PROFILE : zboot.rescue=1 absent" >&2; exit 1; } ;;
esac
# /etc/zboot/pre-root : profil root seulement, et il doit lancer zufs root et
# finir en secours sur échec
if grep -q '/etc/zboot/pre-root ' "$LIST"; then
	[ -n "$ROOTP" ] || { echo "/etc/zboot/pre-root hors du profil root" >&2; exit 1; }
	grep -q '^/bin/zufs root ' "$B1LTE/pre-root.sh" && grep -q 'rescue "pre-root' "$B1LTE/pre-root.sh" ||
		{ echo "root : pre-root.sh sans « zufs root » ou sans secours" >&2; exit 1; }
	grep -q '^do_root()' "$B1LTE/zufs-b1lte.sh" || { echo "root : zufs-b1lte.sh sans mode root" >&2; exit 1; }
else
	[ -z "$ROOTP" ] || { echo "$PROFILE : /etc/zboot/pre-root absent" >&2; exit 1; }
fi
# sysdata (2026-12-12, forme B) : pre-root-sysdata.sh sous /etc/zboot/pre-root,
# overlay et EROFS intégrés, la branche de init qui appelle zroot_assemble ;
# la taille de system relevée ; aucun mkfs (les données ne sont jamais créées
# au démarrage). root (ZR_ARCH, 0.5.1) : inchangé, pre-root.sh, overlay en
# module.
if [ -n "$SYSDATA" ]; then
	[ "$PROFIL_NOM" = sysdata ] && [ "$PROFILE" = root ] && [ -n "$ROOTP" ] ||
		{ echo "SYSDATA hors du profil sysdata" >&2; exit 1; }
	grep -qx "file /etc/zboot/pre-root $B1LTE/pre-root-sysdata.sh 0644 0 0" "$LIST" &&
		[ "$(grep -c '^file /etc/zboot/pre-root ' "$LIST")" = 1 ] ||
		{ echo "sysdata : /etc/zboot/pre-root n'est pas pre-root-sysdata.sh" >&2; exit 1; }
	# ce que root exige de pre-root.sh, exigé de pre-root-sysdata.sh
	grep -q '^/bin/zufs root ' "$B1LTE/pre-root-sysdata.sh" && grep -q 'rescue "pre-root' "$B1LTE/pre-root-sysdata.sh" &&
		tail -n 4 "$B1LTE/pre-root-sysdata.sh" | grep -qxF '	/bin/zdecon demarrage' ||
		{ echo "sysdata : pre-root-sysdata.sh sans « zufs root », sans secours ou sans zdecon à la fin" >&2; exit 1; }
	grep -v '^[[:space:]]*#' "$B1LTE/pre-root-sysdata.sh" | grep -q 'bl_dry' &&
		{ echo "sysdata : pre-root-sysdata.sh règle bl_dry" >&2; exit 1; }
	for s in OVERLAY_FS EROFS_FS EXT4_FS; do
		grep -qx "CONFIG_$s=y" $KOUT/.config || { echo "sysdata : CONFIG_$s n'est pas intégré" >&2; exit 1; }
	done
	grep -qx 'ZBOOT_ROOT=sysdata' "$B1LTE/pre-root-sysdata.sh" &&
		grep -qx 'PR_SYSTEM_SECTORS=11673600' "$B1LTE/pre-root-sysdata.sh" &&
		[ $((11673600 * 512)) = 5976883200 ] ||
		{ echo "sysdata : pre-root-sysdata.sh sans ZBOOT_ROOT=sysdata ou sans la taille de system" >&2; exit 1; }
	grep -qxF 'if [ "${ZBOOT_ROOT:-}" = sysdata ]; then' "$B1LTE/initramfs/init" &&
		grep -qxF '	zroot_assemble' "$B1LTE/initramfs/init" ||
		{ echo "sysdata : init sans la branche zroot_assemble" >&2; exit 1; }
	grep -v '^[[:space:]]*#' "$B1LTE/pre-root-sysdata.sh" | grep -qE 'mkfs|mke2fs|resize2fs|tune2fs' &&
		{ echo "sysdata : pre-root-sysdata.sh crée ou modifie un système de fichiers" >&2; exit 1; }
	# e2fsck (2026-12-12) : une fois chacun, AArch64 statique ; un seul appel,
	# « e2fsck -p » sur userdata, avec son réglage ; codes 0 et 1 seuls acceptés
	[ "$(grep -cxF "file /bin/e2fsck $E2FSCK_BIN 0755 0 0" "$LIST")" = 1 ] &&
		[ "$(grep -c '^file /bin/e2fsck ' "$LIST")" = 1 ] &&
		[ "$(grep -cxF "file /etc/zboot/e2fsck.conf $B1LTE/e2fsck-initramfs.conf 0644 0 0" "$LIST")" = 1 ] ||
		{ echo "sysdata : /bin/e2fsck ou /etc/zboot/e2fsck.conf absent ou en double" >&2; exit 1; }
	h=$("${CROSS_COMPILE}readelf" -lh "$E2FSCK_BIN")
	grep -q 'Machine:.*AArch64' <<<"$h" && grep -q 'Type:.*EXEC' <<<"$h" && ! grep -qE 'INTERP|DYNAMIC' <<<"$h" ||
		{ echo "sysdata : $E2FSCK_BIN n'est pas un exécutable AArch64 statique" >&2; exit 1; }
	grep -qx '	broken_system_clock = 1' "$B1LTE/e2fsck-initramfs.conf" ||
		{ echo "sysdata : e2fsck-initramfs.conf sans broken_system_clock" >&2; exit 1; }
	pe=$(grep -v '^[[:space:]]*#' "$B1LTE/pre-root-sysdata.sh")
	[ "$(grep -c '/bin/e2fsck -' <<<"$pe")" = 1 ] &&
		grep -qF 'E2FSCK_CONFIG=/etc/zboot/e2fsck.conf /bin/e2fsck -p "$pr_ddir/$pr_part" ' <<<"$pe" &&
		grep -qxF '0|1) ;;' <<<"$pe" ||
		{ echo "sysdata : pre-root-sysdata.sh sans « e2fsck -p » sur userdata, ou codes acceptés autres que 0 et 1" >&2; exit 1; }
else
	grep -q "file /etc/zboot/pre-root $B1LTE/pre-root-sysdata.sh " "$LIST" &&
		{ echo "$PROFILE : pre-root-sysdata.sh hors du profil sysdata" >&2; exit 1; }
	grep -qE '^file (/bin/e2fsck|/etc/zboot/e2fsck.conf) ' "$LIST" &&
		{ echo "$PROFILE : e2fsck hors du profil sysdata" >&2; exit 1; }
	[ -z "$ROOTP" ] || grep -qx 'CONFIG_OVERLAY_FS=m' $KOUT/.config ||
		{ echo "root : overlay n'est plus en module (le profil root reste celui de la 0.5.1)" >&2; exit 1; }
fi
# /bin/ztouch (lancé au démarrage) : profils touchboot et root, avec
# zboot.acpm=on et zacpm-b1lte, seulement (accords de x13alx, 2026-11-22) ;
# recoveryram et recovery depuis le 2026-12-12 (demande de x13alx)
if grep -q '/bin/ztouch ' "$LIST"; then
	case "$PROFILE" in touchboot|root|recoveryram|recovery) ;; *) echo "/bin/ztouch hors des profils touchboot, root, recoveryram et recovery" >&2; exit 1 ;; esac
	case " $CMDLINE " in *" zboot.acpm=on "*) ;; *) echo "/bin/ztouch sans zboot.acpm=on" >&2; exit 1 ;; esac
	grep -q '/bin/zacpm-b1lte ' "$LIST" || { echo "/bin/ztouch sans zacpm-b1lte" >&2; exit 1; }
fi
if grep -q '/bin/zacpm-b1lte ' "$LIST"; then
	case " $CMDLINE " in *" zboot.acpm=read "*|*" zboot.acpm=on "*) ;;
	*) echo "zacpm-b1lte sans zboot.acpm=read ni zboot.acpm=on" >&2; exit 1 ;; esac
fi
[ -n "$DECON" ] && { grep -q '^CONFIG_DRM_GEM_DMA_HELPER=m' $KOUT/.config || { echo "DRM_GEM_DMA_HELPER n'est pas un module" >&2; exit 1; }; }
# 2026-12-04 (docs/etudes/etude-luminosite.md) : bx-decon enregistre « bx-panel », la
# classe backlight doit être un module (backlight.ko, chargé avant lui)
[ -n "$DECON" ] && { grep -qx 'CONFIG_BACKLIGHT_CLASS_DEVICE=m' $KOUT/.config || { echo "BACKLIGHT_CLASS_DEVICE n'est pas un module" >&2; exit 1; }; }
# /bin/zdecon (2026-12-03, docs/etudes/etude-cadence.md section 7) : profil root
# seulement, avec --decon, appelé par pre-root.sh après ses contrôles ; aucune
# écriture matérielle dans le script (insmod seulement) ; simpledrm reste dans
# le noyau (repli) ; bx-decon garde son paramètre timing à 0 par défaut et
# retire simpledrm lui-même. zboot.decon : seulement « off », une fois, root.
if grep -q '/bin/zdecon ' "$LIST"; then
	[ -n "$ROOTP" ] || { echo "/bin/zdecon hors du profil root" >&2; exit 1; }
	[ -n "$DECON" ] || { echo "/bin/zdecon sans --decon (bx-decon absent)" >&2; exit 1; }
	tail -n 4 "$B1LTE/pre-root.sh" | grep -qxF '	/bin/zdecon demarrage' ||
		{ echo "root : pre-root.sh ne lance pas « /bin/zdecon demarrage » à la fin" >&2; exit 1; }
	grep -v '^[[:space:]]*#' "$B1LTE/zdecon-b1lte.sh" | grep -qE 'devmem|i2cset|i2ctransfer|i2cget|/dev/mem' &&
		{ echo "zdecon-b1lte.sh touche au matériel (devmem, i2c)" >&2; exit 1; }
	grep -qx 'CONFIG_DRM_SIMPLEDRM=y' $KOUT/.config || { echo "root : simpledrm absent (repli de zdecon)" >&2; exit 1; }
	grep -qx 'static int bx_timing;' "$B1LTE/decon/bx-decon.c" &&
		grep -q 'aperture_remove_conflicting_devices(BX_SBOOT_FB_BASE' "$B1LTE/decon/bx-decon.c" ||
		{ echo "root : bx-decon.c sans timing à 0 par défaut ou sans retrait de simpledrm" >&2; exit 1; }
	# luminosité (2026-12-04, règle 11) : le module reste en simulation par
	# défaut. Depuis luminosite-2 (décision de x13alx : la vraie luminosité
	# d'office), c'est la racine qui la lève (zluminosite-b1lte.service,
	# contrôlé par layer.sh), jamais l'initramfs : ni zdecon ni pre-root ne
	# nomment bl_dry, ni la ligne de commande (insmod ne lirait pas
	# bx_decon.bl_dry=, et un BOOT de secours doit rester en simulation)
	grep -qx 'static bool bx_bl_dry = true;' "$B1LTE/decon/bx-decon.c" ||
		{ echo "root : bx-decon.c sans bl_dry=1 par défaut (luminosité en simulation)" >&2; exit 1; }
	grep -v '^[[:space:]]*#' "$B1LTE/zdecon-b1lte.sh" "$B1LTE/pre-root.sh" | grep -q 'bl_dry' &&
		{ echo "root : zdecon ou pre-root règle bl_dry (la luminosité réelle se lève dans la racine)" >&2; exit 1; }
	# envoi de la luminosité entre deux images (luminosite-2) : fin de l'image
	# qui sort attendue avant les paquets
	grep -q '} else if (!force && bx_bl_wait_frame_out(priv)) {' "$B1LTE/decon/bx-decon.c" ||
		{ echo "root : bx-decon.c envoie la luminosité sans attendre la fin de l'image qui sort" >&2; exit 1; }
else
	[ -z "$ROOTP" ] || { echo "$PROFILE : /bin/zdecon absent" >&2; exit 1; }
fi
case " $CMDLINE " in *" zboot.decon="*) [ -n "$ROOTP" ] || { echo "$PROFILE : zboot.decon hors du profil root" >&2; exit 1; } ;; esac
case " $CMDLINE " in *bl_dry*) echo "$PROFILE : bl_dry sur la ligne de commande (la luminosité se règle dans la racine)" >&2; exit 1 ;; esac
controle_decon_cmdline "$CMDLINE" || exit 1	# zboot.decon=off seul permis
# nom du noyau : le même pour tous les profils, celui de VERSION
grep -qxF "CONFIG_LOCALVERSION=\"$ZTOS_KSUFFIX\"" $KOUT/.config ||
	{ echo "$PROFILE : LOCALVERSION n'est pas $ZTOS_KSUFFIX" >&2; exit 1; }
grep -q '^CONFIG_LOCALVERSION_AUTO=y' $KOUT/.config && { echo "$PROFILE : LOCALVERSION_AUTO actif" >&2; exit 1; }
# redémarrage et extinction : pilotes syscon intégrés, sysrq (tous les profils) ;
# aucun script de l'initramfs n'appelle reboot (erreur : sysrq-b, recovery)
controle_config_redemarrage $KOUT/.config || exit 1
controle_scripts_redemarrage "$B1LTE/initramfs/init" "$B1LTE"/*.sh || exit 1
# CMA (docs/etudes/etude-cadence.md 8.9) : 256 Mio par la configuration seulement,
# jamais remplacée par « cma= » sur la ligne de commande ; CMA_DEBUGFS présent
for s in DMA_CMA=y CMA_SIZE_MBYTES=256 CMA_DEBUGFS=y; do
	grep -qx "CONFIG_$s" $KOUT/.config || { echo "$PROFILE : CONFIG_$s absent" >&2; exit 1; }
done
case " $CMDLINE " in *" cma="*) echo "$PROFILE : cma= sur la ligne de commande" >&2; exit 1 ;; esac
# Wi-Fi : profil root seulement. PCI intégré, tout le reste en modules (aucun
# pilote Wi-Fi ni hôte PCIe dans l'Image) ; dtsi PCIe inclus seulement là.
# Le pilote de l'hôte doit garder dry=1 par défaut, non modifiable après
# chargement ; aucun script de l'initramfs ne charge l'hôte ou brcmfmac.
if [ -n "$WLAN" ]; then
	[ "$PROFILE" = root ] || { echo "Wi-Fi hors du profil root" >&2; exit 1; }
	for s in PCI=y PCI_MSI=y PCI_EXYNOS=m WIRELESS=y CFG80211=m WLAN=y WLAN_VENDOR_BROADCOM=y \
		BRCMUTIL=m BRCMFMAC=m BRCMFMAC_PCIE=y; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
	grep -qx '#include "exynos9820-beyond1lte-pcie.dtsi"' "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-pcie.dtsi non inclus" >&2; exit 1; }
	grep -qx 'static bool dry = true;' "$B1LTE/pcie/pcie-exynos9820.c" &&
		grep -qx 'module_param(dry, bool, 0444);' "$B1LTE/pcie/pcie-exynos9820.c" ||
		{ echo "root : pcie-exynos9820.c sans dry=1 par défaut (0444)" >&2; exit 1; }
else
	bad=$(grep -E '^CONFIG_(PCI|PCIE_DW|PCIE_DW_HOST|PCI_EXYNOS|WIRELESS|CFG80211|WLAN|BRCMUTIL|BRCMFMAC|BRCMFMAC_PCIE|RFKILL)=' $KOUT/.config || true)
	[ -z "$bad" ] || { echo "$PROFILE : PCI ou Wi-Fi présent :" >&2; echo "$bad" >&2; exit 1; }
	grep -q 'exynos9820-beyond1lte-pcie.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi PCIe inclus" >&2; exit 1; }
fi
grep -qE 'pcie|brcmfmac|cfg80211' "$B1LTE/initramfs/init" "$B1LTE"/pre-*.sh "$B1LTE/wdt-pet.sh" &&
	{ echo "un script de l'initramfs parle de pcie, brcmfmac ou cfg80211" >&2; exit 1; }
# GPU : profil root seulement. panfrost et gpu-sched en modules (aucun pilote
# du GPU dans l'Image) ; ce qu'ils demandent d'autre, intégré (rien de plus à
# charger) ; dtsi du GPU inclus seulement là, avec samsung,pmu-syscon ; les
# correctifs de ztOS posés, panfrost à dry=1 par défaut (0444). Aucun script
# de l'initramfs ne charge le GPU. Sur la ligne de commande, seul
# zboot.gpu=off est permis (ztOS 0.4.1, troisième argument, profil root).
if [ -n "$GPU" ]; then
	[ "$PROFILE" = root ] || { echo "GPU hors du profil root" >&2; exit 1; }
	for s in DRM_PANFROST=m DRM_SCHED=m DRM_GEM_SHMEM_HELPER=y IOMMU_IO_PGTABLE_LPAE=y PM_DEVFREQ=y \
		DEVFREQ_GOV_SIMPLE_ONDEMAND=y MFD_SYSCON=y; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
	grep -qx '#include "exynos9820-beyond1lte-gpu.dtsi"' "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-gpu.dtsi non inclus" >&2; exit 1; }
	grep -qxF '	samsung,pmu-syscon = <&pmu_system_controller 0x2104>;' "$E/exynos9820-beyond1lte-gpu.dtsi" ||
		{ echo "root : nœud GPU sans samsung,pmu-syscon" >&2; exit 1; }
	P=$SRC/drivers/gpu/drm/panfrost
	grep -qx 'static bool dry = true;' "$P/panfrost_gpu.c" && grep -qx 'module_param(dry, bool, 0444);' "$P/panfrost_gpu.c" &&
		grep -qxF '	{ .compatible = "samsung,exynos9820-mali", .data = &exynos9820_data },' "$P/panfrost_drv.c" &&
		grep -qx '	.needs_pmu_power_check = true,' "$P/panfrost_drv.c" ||
		{ echo "root : panfrost sans les correctifs de ztOS (dry=1, exynos9820, contrôle PMU)" >&2; exit 1; }
else
	bad=$(grep -E '^CONFIG_DRM_PANFROST=' $KOUT/.config || true)
	[ -z "$bad" ] || { echo "$PROFILE : panfrost présent : $bad" >&2; exit 1; }
	grep -q 'exynos9820-beyond1lte-gpu.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi du GPU inclus" >&2; exit 1; }
fi
grep -qE 'panfrost|gpu.sched|zgpu' "$B1LTE/initramfs/init" "$B1LTE"/pre-*.sh "$B1LTE/wdt-pet.sh" &&
	{ echo "un script de l'initramfs parle de panfrost, gpu-sched ou zgpu" >&2; exit 1; }
controle_gpu_cmdline "$CMDLINE" || exit 1	# zboot.gpu=off seul permis (0.4.1)
# son (ztOS 0.4) : profil root seulement. Le cœur du son et i2c-algo-bit en
# modules, ASoC absent ; ce que demande le pilote (regmap I2C, SHA-256),
# intégré. Aucun script de l'initramfs ne charge le son ; zboot.son jamais sur
# la ligne de commande (son activé d'office, décision 3 ; zboot.son=off se
# tape à la main).
if [ -n "$SON" ]; then
	[ "$PROFILE" = root ] || { echo "son hors du profil root" >&2; exit 1; }
	for s in SOUND=m SND=m SND_TIMER=m SND_PCM=m I2C_ALGOBIT=m REGMAP_I2C=y CRYPTO_LIB_SHA256=y; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
	bad=$(grep -E '^CONFIG_SND_(SOC|USB|SEQUENCER|OSSEMUL|HDA_CORE)=' $KOUT/.config || true)
	[ -z "$bad" ] || { echo "root : son : $bad" >&2; exit 1; }
	grep -qx 'static int dry;' "$B1LTE/son/snd-zrn-abox-b1lte.c" &&
		grep -qx 'module_param(dry, int, 0444);' "$B1LTE/son/snd-zrn-abox-b1lte.c" &&
		grep -qx 'static int vol_max = VOL_MAX_ABSENT;' "$B1LTE/son/snd-zrn-abox-b1lte.c" &&
		grep -qx 'module_param_cb(vol_cap, &vol_cap_ops, &vol_cap, 0644);' "$B1LTE/son/snd-zrn-abox-b1lte.c" ||
		{ echo "root : snd-zrn-abox-b1lte.c sans dry (0444), sans vol_max obligatoire ou sans vol_cap (0.4.1)" >&2; exit 1; }
	# micros (ztOS 0.5, docs/etudes/etude-micro.md) : simulation par défaut (règle 11)
	grep -qx 'static int mic_mode = MIC_SIM;' "$B1LTE/son/snd-zrn-abox-b1lte.c" &&
		grep -qx 'module_param(mic_mode, int, 0444);' "$B1LTE/son/snd-zrn-abox-b1lte.c" ||
		{ echo "root : snd-zrn-abox-b1lte.c sans mic_mode = MIC_SIM (0444) (0.5)" >&2; exit 1; }
	# 0.5.3 (053-son) : le chemin d'appel réel, vss_cp et ipc fermés par défaut
	grep -qx 'static bool seance_son;' "$B1LTE/son/snd-zrn-abox-b1lte.c" &&
		grep -qx 'module_param(seance_son, bool, 0600);' "$B1LTE/son/snd-zrn-abox-b1lte.c" &&
		grep -qx 'static int vss_cp;' "$B1LTE/son/snd-zrn-abox-b1lte.c" &&
		grep -qx 'static int call_mode;' "$B1LTE/son/snd-zrn-abox-b1lte.c" ||
		{ echo "root : snd-zrn-abox-b1lte.c : seance_son, vss_cp ou call_mode pas à 0 par défaut (0.5.3)" >&2; exit 1; }
else
	bad=$(grep -E '^CONFIG_(SOUND|SND)=' $KOUT/.config || true)
	[ -z "$bad" ] || { echo "$PROFILE : son présent : $bad" >&2; exit 1; }
fi
grep -qE 'soundcore|snd[-_]|i2c-algo-bit|zson|abox' "$B1LTE/initramfs/init" "$B1LTE"/pre-*.sh "$B1LTE/wdt-pet.sh" &&
	{ echo "un script de l'initramfs parle du son (soundcore, snd, i2c-algo-bit, zson, abox)" >&2; exit 1; }
case " $CMDLINE " in *" zboot.son="*) echo "zboot.son interdit sur la ligne de commande (son activé d'office ; l'arrêt se tape à la main)" >&2; exit 1 ;; esac
# micros (ztOS 0.5) : leur mode et celui du LDO18M se choisissent sur le
# téléphone (/etc/ztos/micro.*, codec.*), une marche à la fois, jamais dans
# l'image (docs/procedures/procedure-micro.md)
case " $CMDLINE " in *" zboot.micro="* | *" zboot.codec="* | *"mic_mode"*)
	echo "zboot.micro, zboot.codec et mic_mode interdits sur la ligne de commande de l'image (0.5 : /etc/ztos/micro.*, codec.*)" >&2; exit 1 ;; esac
# IIO et V4L2 (ztOS 0.5) : en modules dans le profil root (configuration de
# tous les jours, avec ou sans option d'essai), jamais intégrés ; absents des
# autres profils.
if [ "$PROFILE" = root ]; then
	for s in IIO=m IIO_BUFFER=y IIO_TRIGGERED_BUFFER=m IIO_KFIFO_BUF=m MEDIA_SUPPORT=m MEDIA_CAMERA_SUPPORT=y \
		MEDIA_CONTROLLER=y VIDEO_DEV=m V4L2_ASYNC=m V4L2_FWNODE=m; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent (IIO et V4L2 en modules, 0.5)" >&2; exit 1; }
	done
	bad=$(grep -E '^CONFIG_(VIDEO_[A-Z0-9_]+|DVB_[A-Z0-9_]+|VIDEOBUF2_[A-Z0-9_]+|USB_VIDEO_CLASS|MEDIA_SUBDRV_AUTOSELECT|MEDIA_(ANALOG_TV|DIGITAL_TV|RADIO|SDR|PLATFORM|TEST|USB|PCI)_SUPPORT)=' $KOUT/.config |
		grep -vxE 'CONFIG_VIDEO_(DEV=m|CAMERA_SENSOR=y|V4L2_SUBDEV_API=y|V4L2_I2C=y)' || true)
	[ -z "$bad" ] || { echo "root : V4L2 : $bad" >&2; exit 1; }
else
	bad=$(grep -E '^CONFIG_(IIO|MEDIA_SUPPORT|VIDEO_DEV)=' $KOUT/.config || true)
	[ -z "$bad" ] || { echo "$PROFILE : IIO ou V4L2 présent hors du profil root : $bad" >&2; exit 1; }
fi
# Hub et flash (ztOS 0.5) : HUB=1 et FLASH=1, profil root avec PERIC=1
# seulement (choix_essai). Sans eux : dtsi non inclus (IIO, en module dans
# root, n'est alors appelé par aucun nœud). Aucun script de l'initramfs ne
# parle du hub ni du flash.
if [ "$HO" = 1 ]; then
	for s in SPI=y SPI_S3C64XX=y; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
	grep -qx '#include "exynos9820-beyond1lte-hub.dtsi"' "$E/$DTS" && grep -qx "#define HUB_SPI_HZ $HUB_SPI_HZ" "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-hub.dtsi non inclus, ou sans HUB_SPI_HZ" >&2; exit 1; }
else
	grep -q 'exynos9820-beyond1lte-hub.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi du hub inclus sans HUB=1" >&2; exit 1; }
fi
if [ "$FO" = 1 ]; then
	for s in LEDS_CLASS=y REGMAP_I2C=y I2C_EXYNOS5=m; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
	grep -qx '#include "exynos9820-beyond1lte-flash.dtsi"' "$E/$DTS" && grep -qx "#define FLASH_I2C_HZ $FLASH_I2C_HZ" "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-flash.dtsi non inclus, ou sans FLASH_I2C_HZ" >&2; exit 1; }
else
	grep -q 'exynos9820-beyond1lte-flash.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi du flash inclus sans FLASH=1" >&2; exit 1; }
fi
grep -qE 'bcm4775|shub|industrialio|kfifo_buf|s2mpb02' "$B1LTE/initramfs/init" "$B1LTE"/pre-*.sh "$B1LTE/wdt-pet.sh" &&
	{ echo "un script de l'initramfs parle du hub ou du flash (bcm4775, shub, industrialio, kfifo_buf, s2mpb02)" >&2; exit 1; }
# caméra (ztOS 0.5) : CAM=1, profil root et PERIC=1 seulement (choix_cam). Le
# cœur V4L2 (en modules dans root, contrôlé plus haut) ; dtsi inclus. Sans
# CAM=1 : dtsi non inclus (V4L2 n'est alors appelé par aucun nœud). Aucun
# script de l'initramfs ne parle de la caméra.
if [ "$CA$CU" != 00 ]; then
	for s in PINCTRL_EXYNOS=y GPIOLIB=y REGMAP_I2C=y I2C_EXYNOS5=m REGULATOR=y; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
fi
if [ "$CU" = 1 ]; then
	grep -qx '#include "exynos9820-beyond1lte-cam-ugA.dtsi"' "$E/$DTS" && grep -qx "#define CAM_I2C1_HZ $CAM_I2C1_HZ" "$E/$DTS" &&
		grep -qxF "#define SOCLE_CIS_CLK3 $SOCLE_CIS_CLK3" "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-cam-ugA.dtsi non inclus, ou sans CAM_I2C1_HZ et SOCLE_CIS_CLK3" >&2; exit 1; }
	grep -qx 'static bool dry = true;' "$B1LTE/camera/zcam-s5k-b1lte.c" ||
		{ echo "root : zcam-s5k-b1lte.c sans dry=1 par défaut" >&2; exit 1; }
else
	grep -q 'exynos9820-beyond1lte-cam-ugA.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi de l'ultra grand-angle inclus sans CAM06=1" >&2; exit 1; }
fi
if [ "$CA" = 1 ]; then
	grep -qx '#include "exynos9820-beyond1lte-cam.dtsi"' "$E/$DTS" && grep -qx "#define CAM_I2C_HZ $CAM_I2C_HZ" "$E/$DTS" &&
		grep -qxF "#define SOCLE_CIS_CLK1 $SOCLE_CIS_CLK1" "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-cam.dtsi non inclus, ou sans CAM_I2C_HZ et SOCLE_CIS_CLK1" >&2; exit 1; }
	grep -qx 'static bool dry = true;' "$B1LTE/camera/cam-avant-b1lte.c" ||
		{ echo "root : cam-avant-b1lte.c sans dry=1 par défaut" >&2; exit 1; }
else
	grep -q 'exynos9820-beyond1lte-cam.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi de la caméra inclus sans CAM=1" >&2; exit 1; }
fi
grep -qE 'videodev|v4l2|cam-avant|zcam' "$B1LTE/initramfs/init" "$B1LTE"/pre-*.sh "$B1LTE/wdt-pet.sh" &&
	{ echo "un script de l'initramfs parle de la caméra (videodev, v4l2, cam-avant, zcam)" >&2; exit 1; }
# Bluetooth (ztOS 0.5 ; 0.5.2 : tenu par le noyau) : BT=1, profils root et
# sysdata (choix_bt). Le cœur, hci_uart et btbcm en modules, avec le
# protocole bcm ; dtsi inclus avec sa fréquence et sa vitesse. Intégrés, déjà
# dans la configuration de départ : le bus serdev et son port tty (le nœud
# bluetooth enfant du port), le pilote USI, syscon, pinctrl. Sans BT=1 :
# aucune option BT, dtsi non inclus. Aucun script de l'initramfs ne parle du
# Bluetooth ; zboot.bt jamais sur la ligne de commande (le mode se choisit
# dans la racine, /etc/ztos/bt.on, à la main).
if [ "$BO" = 1 ]; then
	for s in BT=m BT_HCIUART=m BT_HCIUART_BCM=y BT_BCM=m SERIAL_SAMSUNG=y SERIAL_DEV_BUS=y \
		SERIAL_DEV_CTRL_TTYPORT=y EXYNOS_USI=y MFD_SYSCON=y PINCTRL_EXYNOS_ARM64=y; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
	# 0.5.3 (BOOT #112) : RFCOMM, son tty, BNEP et uinput pour bluetoothd
	for s in BT_RFCOMM=m BT_RFCOMM_TTY=y BT_BNEP=m INPUT_UINPUT=m; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent (bluetoothd)" >&2; exit 1; }
	done
	bad=$(grep -E '^CONFIG_BT_(HCIBTUSB|HCIBTSDIO|HIDP|HCIVHCI)=' $KOUT/.config || true)
	[ -z "$bad" ] || { echo "root : Bluetooth : $bad" >&2; exit 1; }
	grep -qx '#include "exynos9820-beyond1lte-bt.dtsi"' "$E/$DTS" && grep -qx "#define BT_UART_HZ $BT_UART_HZ" "$E/$DTS" &&
		grep -qx "#define BT_MAX_SPEED $BV" "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-bt.dtsi non inclus, ou sans BT_UART_HZ ou BT_MAX_SPEED" >&2; exit 1; }
else
	bad=$(grep -E '^CONFIG_BT=' $KOUT/.config || true)
	[ -z "$bad" ] || { echo "$PROFILE : Bluetooth présent sans BT=1 : $bad" >&2; exit 1; }
	grep -q 'exynos9820-beyond1lte-bt.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi du Bluetooth inclus sans BT=1" >&2; exit 1; }
fi
grep -qE 'bluetooth|btbcm|hci_uart|zbt' "$B1LTE/initramfs/init" "$B1LTE"/pre-*.sh "$B1LTE/wdt-pet.sh" &&
	{ echo "un script de l'initramfs parle du Bluetooth (bluetooth, btbcm, hci_uart, zbt)" >&2; exit 1; }
case " $CMDLINE " in *" zboot.bt="*) echo "zboot.bt interdit sur la ligne de commande (le mode se choisit dans la racine)" >&2; exit 1 ;; esac
# RTC du PMIC, voie B (ztOS 0.5.1) : RTC=1, profil root seulement
# (choix_rtc). Rien du noyau à ajouter ; aucun script de l'initramfs ne
# charge zrtc-b1lte.
if [ "$RO" = 1 ]; then
	for s in RTC_CLASS=y RTC_INTF_DEV=y RTC_INTF_SYSFS=y PM_SLEEP=y PINCTRL_EXYNOS=y; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
	grep -qx '#include "exynos9820-beyond1lte-rtc.dtsi"' "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-rtc.dtsi non inclus" >&2; exit 1; }
else
	grep -q 'exynos9820-beyond1lte-rtc.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi de la RTC inclus sans RTC=1" >&2; exit 1; }
fi
grep -qE 'zrtc' "$B1LTE/initramfs/init" "$B1LTE"/pre-*.sh "$B1LTE/wdt-pet.sh" &&
	{ echo "un script de l'initramfs parle de zrtc" >&2; exit 1; }
# TMU (lot « BOOT de sécurité » du 2026-12-13) : notre pilote intégré avec
# TMU=1 seulement, et dans aucun autre cas ; délai de l arrêt forcé après un
# point critique, 30 s, partout ; les trois correctifs dans les sources.
grep -q "ZTOS_EXYNOS9820_TMU" "$SRC/drivers/thermal/samsung/Kconfig" &&
	grep -q "ztos beyond1lte: DT thermal zone" "$SRC/drivers/power/supply/max17042_battery.c" &&
	grep -q "BDADDR_BCM4375B1" "$SRC/drivers/bluetooth/btbcm.c" ||
	{ echo "tmu, jauge, btbcm : un correctif absent de $SRC" >&2; exit 1; }
grep -qx "CONFIG_THERMAL_EMERGENCY_POWEROFF_DELAY_MS=30000" $KOUT/.config &&
	grep -qx "CONFIG_THERMAL_OF=y" $KOUT/.config ||
	{ echo "$PROFILE : THERMAL_OF ou le délai de l arrêt forcé (30000) absent" >&2; exit 1; }
if [ "$TM" = 1 ]; then
	grep -qx "CONFIG_ZTOS_EXYNOS9820_TMU=y" $KOUT/.config || { echo "root : CONFIG_ZTOS_EXYNOS9820_TMU=y absent" >&2; exit 1; }
	grep -qx "#include \"exynos9820-beyond1lte-tmu.dtsi\"" "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-tmu.dtsi non inclus" >&2; exit 1; }
	if [ "$T110" = 1 ]; then
		grep -qx "#include \"exynos9820-beyond1lte-tmu-110.dtsi\"" "$E/$DTS" ||
			{ echo "root : exynos9820-beyond1lte-tmu-110.dtsi non inclus (TMU110=1)" >&2; exit 1; }
	else
		grep -q "exynos9820-beyond1lte-tmu-110.dtsi" "$E/$DTS" && { echo "root : tmu-110 inclus avec TMU110=0" >&2; exit 1; }
	fi
else
	grep -q "^CONFIG_ZTOS_EXYNOS9820_TMU=" $KOUT/.config && { echo "$PROFILE : pilote du TMU sans TMU=1" >&2; exit 1; }
	grep -q "exynos9820-beyond1lte-tmu.dtsi" "$E/$DTS" && { echo "$PROFILE : dtsi du TMU inclus sans TMU=1" >&2; exit 1; }
fi
# MAX77705 (marche 2 de la 0.5.2) : MAX77705=1, profil root seulement
# (choix_max77705). Pilotes du cœur et de la jauge intégrés, correctif de
# révision dans les sources ; dans aucun autre profil (recovery : Q6).
grep -q 'ztos beyond1lte: MD15 PASS2 only' "$SRC/drivers/mfd/max77705.c" ||
	{ echo "max77705 : correctif de révision absent de $SRC" >&2; exit 1; }
if [ "$MO" = 1 ]; then
	for s in MFD_MAX77705=y MFD_SIMPLE_MFD_I2C=y BATTERY_MAX17042=y REGMAP_IRQ=y PINCTRL_EXYNOS=y I2C_EXYNOS5=m; do
		grep -qx "CONFIG_$s" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
	done
	grep -qx '#include "exynos9820-beyond1lte-max77705.dtsi"' "$E/$DTS" ||
		{ echo "root : exynos9820-beyond1lte-max77705.dtsi non inclus" >&2; exit 1; }
else
	grep -q 'exynos9820-beyond1lte-max77705.dtsi' "$E/$DTS" && { echo "$PROFILE : dtsi de la MAX77705 inclus sans MAX77705=1" >&2; exit 1; }
fi
# contrôle : aucun pilote de stockage ne doit avoir survécu. Exception :
# le profil ufsro, et seulement ces quatre symboles, intégrés (=y)
bad=$(grep -E '^CONFIG_(SCSI|MMC|BLK_DEV_SD|SCSI_UFSHCD|SCSI_UFSHCD_[A-Z0-9_]+|SCSI_UFS_[A-Z0-9_]+|USB_STORAGE|USB_F_MASS_STORAGE|MTD|NVME_CORE|ATA|CHR_DEV_SG|BLK_DEV_BSG|BLK_DEV_SR|CHR_DEV_ST)=' $KOUT/.config || true)
UFS_OK='CONFIG_BLK_DEV_SD=y
CONFIG_SCSI=y
CONFIG_SCSI_UFSHCD=y
CONFIG_SCSI_UFSHCD_PLATFORM=y'
if [ -n "$UFS" ]; then
	case "$PROFILE" in ufsro|superro|root|flash|recovery) ;; *) echo "UFS hors des profils ufsro, superro, root, flash et recovery" >&2; exit 1 ;; esac
	[ "$(echo "$bad" | sort)" = "$UFS_OK" ] ||
		{ echo "ufsro : pilotes de stockage inattendus (attendu : $UFS_OK) :" >&2; echo "$bad" >&2; exit 1; }
	for s in EROFS_FS BLK_DEV_LOOP UEVENT_HELPER; do
		grep -q "^CONFIG_$s=y" $KOUT/.config || { echo "ufsro : CONFIG_$s absent" >&2; exit 1; }
	done
	grep -q '^CONFIG_UEVENT_HELPER_PATH=""' $KOUT/.config || { echo "ufsro : UEVENT_HELPER_PATH non vide" >&2; exit 1; }
	grep -q '/bin/zufs ' "$LIST" || { echo "ufsro : /bin/zufs absent" >&2; exit 1; }
	# /bin/zsuper : profil superro seulement
	if grep -q '/bin/zsuper ' "$LIST"; then
		[ "$PROFILE" = superro ] || { echo "/bin/zsuper hors du profil superro" >&2; exit 1; }
	else
		[ "$PROFILE" != superro ] || { echo "superro : /bin/zsuper absent" >&2; exit 1; }
	fi
	if [ -n "$ROOTP" ]; then
		# zacpm-b1lte, ztouch et zboot.acpm=on obligatoires ; zchg en réel
		# (reel, défaut depuis la 0.4.5, lancé par zchg-b1lte.service de
		# l'image), en simulation (dry, BOOT de secours), ou man (à la main)
		grep -q '/bin/zacpm-b1lte ' "$LIST" && grep -q '/bin/ztouch ' "$LIST" ||
			{ echo "root : zacpm-b1lte ou ztouch absent" >&2; exit 1; }
		case " $CMDLINE " in *" zboot.acpm=on "*) ;; *) echo "root : zboot.acpm=on absent" >&2; exit 1 ;; esac
		case " $CMDLINE " in *" zboot.chg=dry "*|*" zboot.chg=man "*|*" zboot.chg=reel "*) ;;
		*" zboot.chg=afc "*) [ "$AF" = afc ] || { echo "root : zboot.chg=afc sans AFC=essai" >&2; exit 1; }
			grep -q '^file /bin/zchg ' "$LIST" || { echo "root : zboot.chg=afc sans /bin/zchg" >&2; exit 1; }
			echo "charge : zboot.chg=afc (BOOT d'essai de la charge rapide ; zchg lancé par afc.sh seulement, après le « oui » de x13alx)" ;;
		*) echo "root : zboot.chg ni dry, ni man, ni reel, ni afc" >&2; exit 1 ;; esac
		# reel : /bin/zchg dans l'initramfs (lancé par personne : wdt-pet.sh
		# relance le chien de garde du chargeur jusqu'à zchg-b1lte.service)
		case " $CMDLINE " in *" zboot.chg=reel "*)
			grep -q '^file /bin/zchg ' "$LIST" || { echo "root : zboot.chg=reel sans /bin/zchg" >&2; exit 1; }
			echo "charge : zboot.chg=reel (charge réelle d'office ; BOOT de secours : argument dry)" ;;
		*" zboot.chg=dry "*) echo "charge : zboot.chg=dry (SIMULATION, BOOT de secours)" ;;
		esac
		for s in CGROUP_BPF BPF_SYSCALL CGROUPS; do
			grep -q "^CONFIG_$s=y" $KOUT/.config || { echo "root : CONFIG_$s absent" >&2; exit 1; }
		done
		# IPsec de l'IMS (0.4.1) : les quatre options en modules, et les
		# algorithmes qu'elles utilisent (modules ou intégrés)
		for s in $IPSEC_IMS; do
			grep -q "^CONFIG_$s=m" $KOUT/.config || { echo "root : CONFIG_$s=m absent (IPsec de l'IMS, VoLTE)" >&2; exit 1; }
		done
		for s in CRYPTO_HMAC CRYPTO_MD5 CRYPTO_SHA1 CRYPTO_CBC CRYPTO_AES CRYPTO_AUTHENC; do
			grep -qE "^CONFIG_$s=(m|y)" $KOUT/.config || { echo "root : CONFIG_$s absent (IPsec de l'IMS, VoLTE)" >&2; exit 1; }
		done
	elif [ "$PROFILE" = recovery ]; then
		# recovery : le tactile comme dans recoveryram (zacpm-b1lte, ztouch,
		# zboot.acpm=on, exigés ensemble) ; init s'arrête dans rescue()
		grep -q '/bin/zacpm-b1lte ' "$LIST" && grep -q '/bin/ztouch ' "$LIST" ||
			{ echo "recovery : zacpm-b1lte ou ztouch absent (tactile)" >&2; exit 1; }
		case " $CMDLINE " in *" zboot.acpm=on "*) ;; *) echo "recovery : zboot.acpm=on absent" >&2; exit 1 ;; esac
		case " $CMDLINE " in *" zboot.rescue=1 "*) ;; *) echo "recovery : zboot.rescue=1 absent" >&2; exit 1 ;; esac
	else
		grep -q '/bin/zacpm-b1lte ' "$LIST" && { echo "ufsro : zacpm-b1lte interdit" >&2; exit 1; }
		case " $CMDLINE " in *" zboot.acpm="*) echo "ufsro : zboot.acpm interdit" >&2; exit 1 ;; esac
		# init s'arrête dans rescue() (boucle sans fin) avant de chercher ZR_ARCH
		case " $CMDLINE " in *" zboot.rescue=1 "*) ;; *) echo "ufsro : zboot.rescue=1 absent" >&2; exit 1 ;; esac
	fi
else
	[ -z "$bad" ] || { echo "pilote de stockage encore présent :" >&2; echo "$bad" >&2; exit 1; }
	grep -q '/bin/zufs ' "$LIST" && { echo "/bin/zufs hors du profil ufsro" >&2; exit 1; }
	grep -q '/bin/zsuper ' "$LIST" && { echo "/bin/zsuper sans UFS" >&2; exit 1; }
fi
# /bin/zverrou : profil verrouram seulement, sans UFS (contrôlé juste au-dessus :
# aucun pilote de stockage), ni zufs, ni pre-root, ni zacpm ; loop, ext4 et
# tmpfs intégrés ; zboot.rescue=1 (contrôlé plus haut pour tout profil sauf root)
if grep -q '/bin/zverrou ' "$LIST"; then
	[ "$PROFILE" = verrouram ] && [ -z "$UFS" ] || { echo "/bin/zverrou hors du profil verrouram" >&2; exit 1; }
	grep -qE '/bin/zufs |/etc/zboot/pre-root |/bin/zacpm-b1lte |/bin/zsuper ' "$LIST" &&
		{ echo "verrouram : zufs, pre-root, zacpm ou zsuper present" >&2; exit 1; }
	for s in BLK_DEV_LOOP EXT4_FS TMPFS; do
		grep -q "^CONFIG_$s=y" $KOUT/.config || { echo "verrouram : CONFIG_$s absent" >&2; exit 1; }
	done
	case " $CMDLINE " in *" zboot.rescue=1 "*) ;; *) echo "verrouram : zboot.rescue=1 absent" >&2; exit 1 ;; esac
else
	[ "$PROFILE" != verrouram ] || { echo "verrouram : /bin/zverrou absent" >&2; exit 1; }
fi
# /bin/zflash : profils flashram (sans stockage), flash et recovery (UFS)
# seulement. zflash-b1lte.sh : jamais de mode réel par défaut (usage, code 2) ;
# deux mots réels, chacun lié à SA partition, à SA taille relevée et à SON
# contrôle par zufs avant chaque dd : ecrire-userdata (zufs flash / flashok,
# 119 126 622 208 octets), ecrire-system (zufs system / systemok,
# 5 976 883 200 octets, DISCARD refusé) ; les variables ne sont posées que
# par ces trois lignes (2026-12-12, commit 7cd80ee)
if grep -q '/bin/zflash ' "$LIST"; then
	case "$PROFILE" in flashram|flash|recovery) ;; *) echo "/bin/zflash hors des profils flashram, flash et recovery" >&2; exit 1 ;; esac
	zf=$B1LTE/zflash-b1lte.sh
	grep -qxF 'ecrire-userdata:1) MODE=ufs CIBLE=userdata ZOPEN=flash ZOK=flashok ;;' "$zf" &&
		grep -qxF 'ecrire-system:1) MODE=ufs CIBLE=system ZOPEN=system ZOK=systemok ;;' "$zf" &&
		grep -qxF 'ram:1) MODE=ram CIBLE=ram ZOPEN= ZOK= ;;' "$zf" &&
		grep -qxF '*) echo "usage : zflash ecrire-userdata | zflash ecrire-system | zflash ram (essai en RAM)" >&2; exit 2 ;;' "$zf" ||
		{ echo "zflash-b1lte.sh : modes ou usage (code 2) non conformes" >&2; exit 1; }
	[ "$(grep -c 'MODE=' "$zf")" = 3 ] && [ "$(grep -c 'CIBLE=' "$zf")" = 3 ] &&
		[ "$(grep -c 'ZOPEN=' "$zf")" = 3 ] && [ "$(grep -c 'ZOK=' "$zf")" = 3 ] ||
		{ echo "zflash-b1lte.sh : MODE, CIBLE, ZOPEN ou ZOK pose ailleurs" >&2; exit 1; }
	grep -qxF '	PSIZE=119126622208	# PARTNAME=userdata, relevé du 2026-11-22 (règle 12)' "$zf" &&
		grep -qxF '	[ "$CIBLE" != system ] || PSIZE=5976883200	# PARTNAME=system, relevé du 2026-12-12' "$zf" &&
		[ "$(grep -c 'PSIZE=[0-9]' "$zf")" = 2 ] && grep -q 'ZFLASH_ZUFS:-/bin/zufs}' "$zf" &&
		grep -qF 'o=$($ZUFS $ZOK 2>&1) || {' "$zf" &&
		grep -qxF '	$ZUFS $ZOPEN > "$W/zufs.log" 2>&1 || { tail -n 3 "$W/zufs.log"; die "zufs $ZOPEN a echoue"; }' "$zf" ||
		{ echo "zflash-b1lte.sh : tailles de userdata et system, ou contrôles par zufs absents" >&2; exit 1; }
	grep -qxF '	[ "$CIBLE" != system ] || { R="ERR DISCARD refuse : pas pour la partition system"; return; }' "$zf" ||
		{ echo "zflash-b1lte.sh : DISCARD non refusé pour system" >&2; exit 1; }
	grep -qE '/bin/zverrou |/etc/zboot/pre-root |/bin/zsuper ' "$LIST" &&
		{ echo "$PROFILE : zverrou, pre-root ou zsuper present" >&2; exit 1; }
	# zacpm et ztouch : le tactile de la recovery seulement (contrôlé avec l'UFS)
	[ "$PROFILE" = recovery ] || ! grep -qE '/bin/zacpm-b1lte |/bin/ztouch ' "$LIST" ||
		{ echo "$PROFILE : zacpm ou ztouch present" >&2; exit 1; }
	case " $CMDLINE " in *" zboot.rescue=1 "*) ;; *) echo "$PROFILE : zboot.rescue=1 absent" >&2; exit 1 ;; esac
	if [ "$PROFILE" = flashram ]; then
		# aucun pilote de stockage (contrôlé plus haut : $bad vide), ni zufs
		[ -z "$UFS" ] || { echo "flashram : UFS present" >&2; exit 1; }
		grep -q '/bin/zufs ' "$LIST" && { echo "flashram : zufs present" >&2; exit 1; }
		for s in BLK_DEV_LOOP EXT4_FS TMPFS; do
			grep -q "^CONFIG_$s=y" $KOUT/.config || { echo "flashram : CONFIG_$s absent" >&2; exit 1; }
		done
	else
		[ -n "$UFS" ] && grep -q '/bin/zufs ' "$LIST" || { echo "$PROFILE : UFS ou zufs absent" >&2; exit 1; }
		zu=$B1LTE/zufs-b1lte.sh
		grep -q '^do_flashok()' "$zu" && [ "$(grep -cxF '	case "$1" in root|flash|system) do_root ;; esac' "$zu")" = 1 ] &&
			[ "$(grep -cxF 'case "$1" in root|flash|system) do_root ;; esac' "$zu")" = 1 ] &&
			grep -qxF 'flashok|systemok) do_flashok ;;' "$zu" &&
			grep -qxF 'system|systemok) TNAME=system TSIZE=$SYSTEM_SIZE ;;' "$zu" &&
			grep -qxF '*) TNAME=userdata TSIZE=$USERDATA_SIZE ;;' "$zu" &&
			grep -q '^SYSTEM_SIZE=5976883200	' "$zu" && grep -q '^USERDATA_SIZE=119126622208	' "$zu" ||
			{ echo "$PROFILE : zufs-b1lte.sh sans modes flash, flashok, system et systemok conformes" >&2; exit 1; }
	fi
else
	case "$PROFILE" in flashram|flash|recovery) echo "$PROFILE : /bin/zflash absent" >&2; exit 1 ;; esac
fi
# /bin/zdata, /bin/mke2fs, /etc/zrecovery/reinstall et reset (2026-12-12) :
# profil recovery seulement, tous ensemble. zdata : jamais de mode réel par
# défaut (usage, code 2), userdata seule (zufs flash / flashok, taille
# relevée), mke2fs pris dans /bin. mke2fs : AArch64 statique. blkdiscard :
# l'applet de busybox (l'appel BLKDISCARD est dans le bloc du noyau, sans
# option). Crochets : reinstall exige « garder-donnees » ou
# « effacer-donnees » (sinon code 2, rien fait), n'écrit le système que par
# « zflash ecrire-system » (code 3 de zflash : annulé, rien ne suit), puis
# les données par « zdata creer-userdata » si elles sont absentes, ou
# « zdata effacer-userdata » SEULEMENT si elles existent et que l'écran a
# annoncé leur effacement (effacer-donnees, recovery 1.2), après le système ;
# reset n'appelle que « zdata effacer-userdata ».
if grep -qE '/bin/zdata |/bin/mke2fs |/bin/zsha256 |/etc/zrecovery' "$LIST"; then
	[ "$PROFILE" = recovery ] && [ -n "$ZDATA" ] || { echo "zdata, mke2fs, zsha256 ou crochets hors du profil recovery" >&2; exit 1; }
	# zsha256 (recovery 1.2) : AArch64 statique ; zflash le prend dans /bin
	# et ne s'y fie qu'après l'avoir comparé à busybox (controle_outil)
	h=$("${CROSS_COMPILE}readelf" -lh "$ZSHA256_BIN")
	grep -q 'Machine:.*AArch64' <<<"$h" && grep -q 'Type:.*EXEC' <<<"$h" && ! grep -qE 'INTERP|DYNAMIC' <<<"$h" ||
		{ echo "recovery : $ZSHA256_BIN n'est pas un exécutable AArch64 statique" >&2; exit 1; }
	grep -qxF 'ZSHA256=${ZFLASH_ZSHA256:-/bin/zsha256}' "$B1LTE/zflash-b1lte.sh" &&
		grep -qxF 'controle_outil || true' "$B1LTE/zflash-b1lte.sh" &&
		[ "$(grep -c '^	: > "$W/sha.outil"$' "$B1LTE/zflash-b1lte.sh")" = 1 ] ||
		{ echo "zflash-b1lte.sh : zsha256 sans le contrôle contre busybox" >&2; exit 1; }
	for f in "/bin/zdata $B1LTE/zdata-b1lte.sh" "/bin/mke2fs $MKE2FS_BIN" "/bin/zsha256 $ZSHA256_BIN" \
		"/etc/zrecovery/reinstall $B1LTE/zrecovery-reinstall.sh" "/etc/zrecovery/reset $B1LTE/zrecovery-reset.sh" \
		"/etc/zrecovery/console $B1LTE/zrecovery-console.sh" "/etc/zrecovery/usb-shell $B1LTE/zrecovery-usb-shell.sh" \
		"/bin/zboot-ecrire $B1LTE/zboot-ecrire.sh"; do	# usb-shell (shell 11, 2026-12-14) ; zboot-ecrire (6eba1b8, relu par le shell 1)
		[ "$(grep -cxF "file $f 0755 0 0" "$LIST")" = 1 ] || { echo "recovery : « $f » absent ou en double" >&2; exit 1; }
	done
	zd=$B1LTE/zdata-b1lte.sh
	grep -qxF 'etat:1|creer-userdata:1|effacer-userdata:1|console-etat:1|nv-etat:1|console-on:1|console-off:1|usb-etat:1|usb-effacer:1) MODE=$1 ;;' "$zd" &&
		grep -qxF '*) echo "usage : zdata etat | zdata creer-userdata | zdata effacer-userdata | zdata console-etat | zdata nv-etat | zdata console-on | zdata console-off | zdata usb-etat | zdata usb-effacer" >&2; exit 2 ;;' "$zd" &&
		[ "$(grep -c 'MODE=' "$zd")" = 1 ] ||
		{ echo "zdata-b1lte.sh : modes ou usage (code 2) non conformes" >&2; exit 1; }
	grep -qxF 'PSIZE=119126622208	# PARTNAME=userdata, relevé du 2026-11-22 (règle 12)' "$zd" &&
		[ "$(grep -c 'PSIZE=' "$zd")" = 1 ] && grep -qxF 'ZUFS=${ZDATA_ZUFS:-/bin/zufs}' "$zd" &&
		grep -qxF 'MKE2FS=${ZDATA_MKE2FS:-/bin/mke2fs}' "$zd" &&
		grep -qF 'o=$($ZUFS flashok 2>&1) || {' "$zd" &&
		grep -qxF '$ZUFS flash > "$W/zufs.log" 2>&1 || { tail -n 3 "$W/zufs.log"; die "zufs flash a echoue"; }' "$zd" &&
		! grep -qE 'ZUFS (system|root)' "$zd" ||
		{ echo "zdata-b1lte.sh : taille de userdata, zufs flash / flashok ou mke2fs non conformes" >&2; exit 1; }
	h=$("${CROSS_COMPILE}readelf" -lh "$MKE2FS_BIN")
	grep -q 'Machine:.*AArch64' <<<"$h" && grep -q 'Type:.*EXEC' <<<"$h" && ! grep -qE 'INTERP|DYNAMIC' <<<"$h" ||
		{ echo "recovery : $MKE2FS_BIN n'est pas un exécutable AArch64 statique" >&2; exit 1; }
	# grep -c, pas -q : -q quitte au premier résultat, strings reçoit SIGPIPE
	# et pipefail fait échouer le tube (code 141), au hasard de la vitesse
	[ "$(strings -a "$BB" | grep -cx blkdiscard)" -ge 1 ] ||
		{ echo "recovery : busybox sans l'applet blkdiscard" >&2; exit 1; }
	ri=$(grep -v '^[[:space:]]*#' "$B1LTE/zrecovery-reinstall.sh")
	# l'ordre : le choix, zflash, son code 3 (annulé : rien ne suit), l'état, puis seulement l'effacement
	ri_n() { grep -nF -- "$1" <<<"$ri" | head -n 1 | cut -d: -f1; }
	[ "$(ri_n 'DONNEES=$1')" -lt "$(ri_n '"$BIN/zflash" ecrire-system')" ] &&
		[ "$(ri_n '"$BIN/zflash" ecrire-system')" -lt "$(ri_n 'exit 3 ;;')" ] &&
		[ "$(ri_n 'exit 3 ;;')" -lt "$(ri_n '"$BIN/zdata" etat >> ')" ] &&
		[ "$(ri_n '"$BIN/zdata" etat >> ')" -lt "$(ri_n '"$BIN/zdata" effacer-userdata >> ')" ] &&
		grep -qxF '"$BIN/zflash" ecrire-system >> "$L" 2>&1' <<<"$ri" &&
		grep -qxF 'garder-donnees:1|effacer-donnees:1) DONNEES=$1 ;;' <<<"$ri" &&
		grep -qxF '*) echo "usage : reinstall garder-donnees | reinstall effacer-donnees" >&2; exit 2 ;;' <<<"$ri" &&
		[ "$(grep -c 'zflash' <<<"$ri")" = 1 ] && [ "$(grep -c "zdata" <<<"$ri")" = 3 ] &&
		[ "$(grep -c 'effacer-userdata' <<<"$ri")" = 1 ] && [ "$(grep -c 'DONNEES=' <<<"$ri")" = 1 ] &&
		[ "$(grep -c 'exit 3' <<<"$ri")" = 1 ] &&
		grep -A2 -xF '0:effacer-donnees)' <<<"$ri" | grep -qF '"$BIN/zdata" effacer-userdata >> ' &&
		grep -q '^3:[*])	"$BIN/zdata" creer-userdata >> ' <<<"$ri" && grep -qxF '*)	echo "reinstall : etat des donnees illisible" >> "$L"; exit 1 ;;' <<<"$ri" &&
		! grep -qE 'ecrire-userdata|mke2fs|blkdiscard|dd ' <<<"$ri" ||
		{ echo "recovery : zrecovery-reinstall.sh fait autre chose que « zflash ecrire-system » puis zdata etat / creer-userdata / effacer-userdata (effacer-donnees seulement)" >&2; exit 1; }
	rs=$(grep -v '^[[:space:]]*#' "$B1LTE/zrecovery-reset.sh")
	[ "$(grep -c 'zdata' <<<"$rs")" = 1 ] &&
		grep -qxF '"$BIN/zdata" effacer-userdata >> "$L" 2>&1 || { echo "reset : echec" >> "$L"; exit 1; }' <<<"$rs" &&
		! grep -qE 'zflash|mke2fs|blkdiscard|dd ' <<<"$rs" ||
		{ echo "recovery : zrecovery-reset.sh fait autre chose que « zdata effacer-userdata »" >&2; exit 1; }
	# recovery 1.2 (2026-12-12) : console n'appelle que « zdata console-on » ou
	# « console-off », selon un mot exigé ; zdata monte les données en écriture
	# une seule fois (cible revérifiée juste avant), en lecture seule sans
	# rejeu pour console-etat, et n'efface jamais $W tant qu'il y a un montage
	co=$(grep -v '^[[:space:]]*#' "$B1LTE/zrecovery-console.sh")
	[ "$(grep -c 'zdata' <<<"$co")" = 1 ] && grep -qxF '"$BIN/zdata" "$ZMODE" >> "$L" 2>&1' <<<"$co" &&
		[ "$(grep -c 'ZMODE=' <<<"$co")" = 2 ] && grep -qxF 'on:1) ZMODE=console-on ;;' <<<"$co" &&
		grep -qxF 'off:1) ZMODE=console-off ;;' <<<"$co" &&
		grep -qxF '*) echo "usage : console on | console off" >&2; exit 2 ;;' <<<"$co" &&
		! grep -qE 'zflash|mke2fs|blkdiscard|dd |userdata|mount|rm ' <<<"$co" ||
		{ echo "recovery : zrecovery-console.sh fait autre chose que « zdata console-on » ou « console-off »" >&2; exit 1; }
	zc=$(grep -v '^[[:space:]]*#' "$zd")
	[ "$(grep -c 'mount -t ext4' <<<"$zc")" = 2 ] &&
		grep -qxF '	mount -t ext4 -o rw,noatime,nosuid,nodev,noexec "$T" "$M" 2> "$W/mount.err" ||' <<<"$zc" &&
		grep -B1 -xF '	mount -t ext4 -o rw,noatime,nosuid,nodev,noexec "$T" "$M" 2> "$W/mount.err" ||' <<<"$zc" | grep -qxF '	tgt || die "montage : cible non conforme"' &&
		grep -qxF '	mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$DEV/$P" "$M" 2> "$W/mount.err" ||' <<<"$zc" &&
		[ "$(grep -c 'rm -rf' <<<"$zc")" = 1 ] && grep -B1 -xF '		rm -rf "${W:?}"' <<<"$zc" | grep -qxF '	else' &&
		grep -qxF '	if monte "$M"; then' <<<"$zc" &&
		grep -qxF 'TEMOIN=$TEMOIN_DIR/console-serie.on' <<<"$zc" && grep -qxF 'TEMOIN_DIR=var/lib/ztos' <<<"$zc" ||
		{ echo "zdata-b1lte.sh : montages de la console série, témoin ou effacement de \$W non conformes" >&2; exit 1; }
else
	[ "$PROFILE" != recovery ] || { echo "recovery : zdata, mke2fs et crochets absents" >&2; exit 1; }
fi
# /bin/zrecovery et /etc/zboot/rescue-ui (2026-12-12) : profil recoveryram
# seulement, ensemble, sans stockage (aucun pilote : $bad vide, contrôlé plus
# haut), ni zufs, ni aucun autre outil d'écriture ou de matériel ; rescue=1.
# Seule exception, le tactile (2026-12-12, demande de x13alx) : zacpm-b1lte,
# /bin/ztouch et zboot.acpm=on, exigés ensemble, comme dans touchboot et root
# (pre-usb.sh lance ztouch en arrière-plan, avant usb_up et rescue()).
# Le crochet lance zrecovery à blanc, et rien d'autre ; init le lance dans
# rescue() et rend le shell de tty0 à son retour. Le binaire : statique
# (aucun interpréteur, aucune section dynamique), AArch64.
# recovery (2026-12-12, avec l'UFS) : mêmes exigences, sauf le stockage et le
# crochet : l'UFS, zufs, zflash, zdata, mke2fs et les crochets de zrecovery
# (contrôlés plus haut) ; toujours ni pre-root, ni zsuper, ni zverrou, ni
# zdecon. rescue-ui est zrecovery-ui.sh, qui lance « zufs » sans argument
# (tout en lecture seule, rien de monté) AVANT zrecovery, et zrecovery
# --sans-stockage seulement si zufs échoue.
if grep -qE '/bin/zrecovery |/etc/zboot/rescue-ui ' "$LIST"; then
	case "$PROFILE" in recoveryram|recovery) ;; *) false ;; esac && [ -n "$ZREC" ] ||
		{ echo "/bin/zrecovery ou rescue-ui hors des profils recoveryram et recovery" >&2; exit 1; }
	grep -q '/bin/zrecovery ' "$LIST" && grep -q '/etc/zboot/rescue-ui ' "$LIST" ||
		{ echo "$PROFILE : zrecovery sans rescue-ui, ou l'inverse" >&2; exit 1; }
	grep -qE '/etc/zboot/pre-root |/bin/zsuper |/bin/zverrou |/bin/zdecon ' "$LIST" &&
		{ echo "$PROFILE : pre-root, zsuper, zverrou ou zdecon present" >&2; exit 1; }
	if [ "$PROFILE" = recoveryram ]; then
		[ -z "$UFS$ZFLASH$ZDATA" ] || { echo "recoveryram : UFS, zflash ou zdata present" >&2; exit 1; }
		grep -qE '/bin/zufs |/bin/zflash |/bin/zdata |/bin/mke2fs |/bin/zsha256 |/bin/zsysver |/etc/zrecovery' "$LIST" &&
			{ echo "recoveryram : zufs, zflash, zdata, mke2fs ou crochets present" >&2; exit 1; }
		grep -qxF "file /etc/zboot/rescue-ui $B1LTE/zrecovery-ram.sh 0755 0 0" "$LIST" ||
			{ echo "recoveryram : rescue-ui n'est pas zrecovery-ram.sh" >&2; exit 1; }
		[ "$(grep -v '^[[:space:]]*#' "$B1LTE/zrecovery-ram.sh" | grep -c .)" = 1 ] &&
			grep -qxF 'exec /bin/zrecovery --sans-stockage >> /run/zrecovery.log 2>&1' "$B1LTE/zrecovery-ram.sh" ||
			{ echo "recoveryram : zrecovery-ram.sh ne lance pas seulement « zrecovery --sans-stockage »" >&2; exit 1; }
	else
		[ -n "$UFS" ] && [ -n "$ZFLASH" ] && [ -n "$ZDATA" ] || { echo "recovery : UFS, zflash ou zdata absent" >&2; exit 1; }
		grep -q '/bin/zufs ' "$LIST" && grep -q '/bin/zflash ' "$LIST" ||
			{ echo "recovery : zufs ou zflash absent" >&2; exit 1; }
		grep -qxF "file /etc/zboot/rescue-ui $B1LTE/zrecovery-ui.sh 0755 0 0" "$LIST" &&
			[ "$(grep -c '^file /etc/zboot/rescue-ui ' "$LIST")" = 1 ] ||
			{ echo "recovery : rescue-ui n'est pas zrecovery-ui.sh" >&2; exit 1; }
		# le crochet en entier, hors commentaires : zufs d'abord, puis zsysver
		# (section 15), puis zrecovery ; sans stockage si system reste monté.
		# 0.6 (shell 11, relu par le shell 13) : entre zufs et zsysver, le
		# shell par USB, ouvert seulement sur demande de ztOS (--usb-ouvert)
		[ "$(grep -v '^[[:space:]]*#' "$B1LTE/zrecovery-ui.sh")" = 'if /bin/zufs > /run/zufs-recovery.log 2>&1; then
	U=
	if [ -x /etc/zrecovery/usb-shell ] && /etc/zrecovery/usb-shell demande > /dev/null 2>&1; then
		U=--usb-ouvert
		echo "zrecovery-ui : shell par USB ouvert (demande de ztOS)" >> /run/zrecovery.log
	fi
	/bin/zsysver /run/zr-systeme > /run/zsysver.log 2>&1
	case $? in
	0) exec /bin/zrecovery --systeme /run/zr-systeme $U >> /run/zrecovery.log 2>&1 ;;
	3) echo "zrecovery-ui : system reste monte, mode sans stockage" >> /run/zrecovery.log
	   exec /bin/zrecovery --sans-stockage $U >> /run/zrecovery.log 2>&1 ;;
	esac
	exec /bin/zrecovery $U >> /run/zrecovery.log 2>&1
fi
echo "zrecovery-ui : zufs a echoue, mode sans stockage" >> /run/zrecovery.log
exec /bin/zrecovery --sans-stockage >> /run/zrecovery.log 2>&1' ] ||
			{ echo "recovery : zrecovery-ui.sh ne lance pas « zufs », zsysver puis zrecovery, et rien d'autre" >&2; exit 1; }
		# zsysver (section 15, point 4) : présent une fois ; dans son code, la
		# seule partition system (taille), la lecture seule vérifiée avant le
		# montage, EROFS en ro seulement, le démontage vérifié ; ni zufs, ni
		# écriture de bloc, ni userdata, ni efs
		grep -qxF "file /bin/zsysver $B1LTE/zsysver-b1lte.sh 0755 0 0" "$LIST" &&
			[ "$(grep -c '^file /bin/zsysver ' "$LIST")" = 1 ] ||
			{ echo "recovery : /bin/zsysver absent ou en double" >&2; exit 1; }
		c=$(grep -v '^[[:space:]]*#' "$B1LTE/zsysver-b1lte.sh")
		grep -qxF "	[ -r \"\$u\" ] && grep -qx 'PARTNAME=system' \"\$u\" || continue" <<<"$c" &&
			grep -qF 'PSIZE=5976883200' <<<"$c" &&
			grep -qF '[ "$(cat "$SYS/class/block/$P/ro" 2>/dev/null)" = 1 ] && [ "$("$BLOCKDEV" --getro "$DEV/$P" 2>/dev/null)" = 1 ] ||' <<<"$c" &&
			grep -qF 'if ! "$MOUNT" -t erofs -o ro,nosuid,nodev,noexec "$DEV/$P" "$M" 2>/dev/null; then' <<<"$c" &&
			[ "$(grep -c '"$MOUNT" ' <<<"$c")" = 1 ] &&
			grep -qF 'if grep -q " $M " "$MOUNTS" 2>/dev/null; then' <<<"$c" &&
			! grep -qE 'zufs|zflash|zdata|userdata|efs|--setrw|rw,|remount|(^|[;&|[:space:]])(dd|mkfs[.a-z0-9]*|blkdiscard)[[:space:]]' <<<"$c" ||
			{ echo "recovery : zsysver-b1lte.sh n'est pas la lecture seule attendue" >&2; exit 1; }
	fi
	grep -q '/bin/zacpm-b1lte ' "$LIST" && grep -q '/bin/ztouch ' "$LIST" ||
		{ echo "$PROFILE : zacpm-b1lte ou ztouch absent (tactile)" >&2; exit 1; }
	case " $CMDLINE " in *" zboot.acpm=on "*) ;; *) echo "$PROFILE : zboot.acpm=on absent" >&2; exit 1 ;; esac
	case " $CMDLINE " in *" zboot.rescue=1 "*) ;; *) echo "$PROFILE : zboot.rescue=1 absent" >&2; exit 1 ;; esac
	grep -qxF '	if [ -x /etc/zboot/rescue-ui ]; then' "$B1LTE/initramfs/init" &&
		grep -qxF '		/etc/zboot/rescue-ui' "$B1LTE/initramfs/init" ||
		{ echo "$PROFILE : init ne lance pas /etc/zboot/rescue-ui dans rescue()" >&2; exit 1; }
	h=$("${CROSS_COMPILE}readelf" -lh "$ZRB/zrecovery")
	grep -q 'Machine:.*AArch64' <<<"$h" && grep -q 'Type:.*EXEC' <<<"$h" && ! grep -qE 'INTERP|DYNAMIC' <<<"$h" ||
		{ echo "$PROFILE : zrecovery n'est pas un exécutable AArch64 statique" >&2; exit 1; }
else
	case "$PROFILE" in recoveryram|recovery) echo "$PROFILE : /bin/zrecovery absent" >&2; exit 1 ;; esac
fi
grep -E '^CONFIG_(CMDLINE|CMDLINE_FORCE|USB_DWC3|PHY_EXYNOS5_USBDRD|I2C_EXYNOS5|DRM_SIMPLEDRM|PSTORE_RAM)=' $KOUT/.config

echo "=== noyau ==="
# nom et numéro (ztOS 0.4) : utilisateur et hôte fixes, numéro du compteur
# hors du dépôt
case $(realpath -m "$WORK") in "$ROOT"|"$ROOT"/*) echo "WORK=$WORK est dans le dépôt" >&2; exit 1 ;; esac
# compteur commun au BOOT et à la recovery (2026-12-12), hors du dépôt
ZTOS_COMPTEUR=${ZTOS_COMPTEUR:-$HOME/src/ztos-numero-noyau}
case $(realpath -m "$ZTOS_COMPTEUR") in "$ROOT"|"$ROOT"/*) echo "ZTOS_COMPTEUR=$ZTOS_COMPTEUR est dans le dépôt" >&2; exit 1 ;; esac
KVER=$(make -s kernelversion)
[[ $KVER =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version de Linux illisible : $KVER" >&2; exit 1; }
KBUILD_BUILD_VERSION=$(numero_construction "$ZTOS_COMPTEUR" "$KOUT/.version" "$WORK/kbuild-version" \
	"$HOME/src/b1-build/kbuild-version" "$HOME/src/b1-build-recovery/kbuild-version") || exit 1
export KBUILD_BUILD_USER=x13alx KBUILD_BUILD_HOST=ztos KBUILD_BUILD_VERSION
echo "noyau $KVER$ZTOS_KSUFFIX #$KBUILD_BUILD_VERSION ($KBUILD_BUILD_USER@$KBUILD_BUILD_HOST)"
LOG=$WORK/kernel-build.log
: > "$LOG"
# les modules sont liés au vmlinux qui les porte : Image, modules, puis Image
make -j"$(nproc)" O=$KOUT Image >> "$LOG" 2>&1 ||
	{ grep -nE '\*\*\*|error:|Error [0-9]|undefined reference' "$LOG" | head -40; exit 1; }
# shellcheck disable=SC2086
make -j"$(nproc)" O=$KOUT $MOD_SRCS >> "$LOG" 2>&1 ||
	{ grep -nE '\*\*\*|error:|Error [0-9]|undefined' "$LOG" | head -40; exit 1; }
MODS=$WORK/modules
rm -rf "$MODS"
mkdir -p "$MODS"
for m in $ALL_MODS; do
	cp "$KOUT/$(cd $KOUT && find drivers -name "$m")" "$MODS/$m"
done
for m in $USB_MODS; do echo "$m" >> "$MODS/order"; done
# --decon : bx-decon (module externe, kernel/beyond1lte/decon), l'aide GEM
# DMA et, depuis le 2026-12-04, la classe backlight (bx-panel, luminosité ;
# docs/etudes/etude-luminosite.md). Dans l'initramfs (pas de stockage pour les
# apporter), HORS du fichier order : rien ne les charge, seulement insmod à la
# main ou /bin/zdecon (profil root).
DECON_MODS=
if [ -n "$DECON" ]; then
	rm -rf "$WORK/decon-module"
	cp -r "$B1LTE/decon" "$WORK/decon-module"
	make -j"$(nproc)" O=$KOUT drivers/gpu/drm/drm_dma_helper.ko drivers/video/backlight/backlight.ko >> "$LOG" 2>&1 &&
	make -j"$(nproc)" O=$KOUT M="$WORK/decon-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp "$KOUT/drivers/video/backlight/backlight.ko" "$KOUT/drivers/gpu/drm/drm_dma_helper.ko" \
		"$WORK/decon-module/bx-decon.ko" "$MODS/"
	DECON_MODS="backlight.ko drm_dma_helper.ko bx-decon.ko"
fi
# ufsro : l'hôte UFS (module externe, kernel/beyond1lte/ufs), HORS du
# fichier order : seul /bin/zufs le charge, à la main
UFS_MODS=
if [ -n "$UFS" ]; then
	rm -rf "${WORK:?}/ufs-module"
	cp -r "$B1LTE/ufs" "$WORK/ufs-module"
	rm -f "$WORK/ufs-module/README.md"
	make -j"$(nproc)" O=$KOUT M="$WORK/ufs-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp "$WORK/ufs-module/ufs-exynos9820.ko" "$MODS/"
	UFS_MODS=ufs-exynos9820.ko
fi
# root : l'hôte PCIe (module externe, kernel/beyond1lte/pcie), cfg80211,
# brcmutil, brcmfmac et sa partie WCC, comme beyondx ; gpu-sched et panfrost
# (ztOS 0.4). HORS de l'initramfs : ils vont dans l'image système
# (build-b1lte-image.sh --modules), où seuls zwlan-b1lte (Wi-Fi) et
# zgpu-b1lte (GPU) les chargent.
WLAN_MODS=
if [ -n "$WLAN" ]; then
	rm -rf "${WORK:?}/pcie-module" "${WORK:?}/root-modules"
	cp -r "$B1LTE/pcie" "$WORK/pcie-module"
	BRCM=drivers/net/wireless/broadcom/brcm80211
	make -j"$(nproc)" O=$KOUT net/wireless/cfg80211.ko \
		$BRCM/brcmutil/brcmutil.ko $BRCM/brcmfmac/brcmfmac.ko \
		$BRCM/brcmfmac/wcc/brcmfmac-wcc.ko >> "$LOG" 2>&1 &&
	make -j"$(nproc)" O=$KOUT M="$WORK/pcie-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	mkdir -p "$WORK/root-modules"
	cp "$WORK/pcie-module/pcie-exynos9820.ko" $KOUT/net/wireless/cfg80211.ko \
		$KOUT/$BRCM/brcmutil/brcmutil.ko $KOUT/$BRCM/brcmfmac/brcmfmac.ko \
		$KOUT/$BRCM/brcmfmac/wcc/brcmfmac-wcc.ko "$WORK/root-modules/"
	WLAN_MODS="pcie-exynos9820.ko cfg80211.ko brcmutil.ko brcmfmac.ko brcmfmac-wcc.ko"
fi
GPU_MODS=
if [ -n "$GPU" ]; then
	make -j"$(nproc)" O=$KOUT drivers/gpu/drm/scheduler/gpu-sched.ko \
		drivers/gpu/drm/panfrost/panfrost.ko >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp $KOUT/drivers/gpu/drm/scheduler/gpu-sched.ko $KOUT/drivers/gpu/drm/panfrost/panfrost.ko "$WORK/root-modules/"
	GPU_MODS="gpu-sched.ko panfrost.ko"
fi
# son (ztOS 0.4) : le cœur du son, puis le pilote (module externe,
# kernel/beyond1lte/son : son Kbuild inclut cs35l41-lib.c et cs_dsp.c de CET
# arbre, sans rien y copier). TOUT DE SUITE après le cœur : une construction de
# .ko isolés réécrit Module.symvers avec les exports de vmlinux et des seuls
# modules de cette commande, et le pilote a besoin de ceux de snd et snd-pcm
# (sans KBUILD_MODPOST_WARN : un symbole manquant arrête la construction).
SON_MODS=
if [ -n "$SON" ]; then
	rm -rf "${WORK:?}/son-module"
	cp -r "$B1LTE/son" "$WORK/son-module"
	make -j"$(nproc)" O=$KOUT sound/soundcore.ko sound/core/snd.ko sound/core/snd-timer.ko \
		sound/core/snd-pcm.ko drivers/i2c/algos/i2c-algo-bit.ko >> "$LOG" 2>&1 &&
	make -j"$(nproc)" O=$KOUT M="$WORK/son-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp $KOUT/sound/soundcore.ko $KOUT/sound/core/snd.ko $KOUT/sound/core/snd-timer.ko \
		$KOUT/sound/core/snd-pcm.ko $KOUT/drivers/i2c/algos/i2c-algo-bit.ko \
		"$WORK/son-module/snd-zrn-abox-b1lte.ko" "$WORK/root-modules/"
	SON_MODS="soundcore.ko snd.ko snd-timer.ko snd-pcm.ko i2c-algo-bit.ko snd-zrn-abox-b1lte.ko"
fi
# Hub et flash (ztOS 0.5) : modules d'essai, à part (OUT/NOM.essai), jamais
# dans l'initramfs ni dans OUT/NOM.modules. Le cœur IIO, puis bcm4775-shub
# TOUT DE SUITE après (Module.symvers, comme le son) : la copie de B0
# corrigée par 0001-ztos-beyond1lte.patch (--fuzz=0). s2mpb02-flash-b1lte
# n'a besoin que de vmlinux.
ESSAI_MODS=
rm -rf "${WORK:?}/essai-modules"
if [ "$HO" = 1 ]; then
	rm -rf "${WORK:?}/hub-module"
	mkdir -p "$WORK/hub-module" "$WORK/essai-modules"
	cp "$B1LTE/hub/bcm4775-shub.c" "$B1LTE/hub/Kbuild" "$WORK/hub-module/"
	patch -d "$WORK/hub-module" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s \
		< "$B1LTE/hub/0001-ztos-beyond1lte.patch" || { echo "root : 0001-ztos-beyond1lte.patch refusé" >&2; exit 1; }
	make -j"$(nproc)" O=$KOUT drivers/iio/industrialio.ko drivers/iio/buffer/kfifo_buf.ko \
		drivers/iio/buffer/industrialio-triggered-buffer.ko >> "$LOG" 2>&1 &&
	make -j"$(nproc)" O=$KOUT M="$WORK/hub-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp $KOUT/drivers/iio/industrialio.ko $KOUT/drivers/iio/buffer/kfifo_buf.ko \
		$KOUT/drivers/iio/buffer/industrialio-triggered-buffer.ko "$WORK/hub-module/bcm4775-shub.ko" \
		"$WORK/essai-modules/"
	ESSAI_MODS="industrialio.ko kfifo_buf.ko industrialio-triggered-buffer.ko bcm4775-shub.ko"
fi
FLASH_MODS=
if [ "$FO" = 1 ]; then
	rm -rf "${WORK:?}/flash-module"
	mkdir -p "$WORK/flash-module" "$WORK/essai-modules"
	cp "$B1LTE/flash/s2mpb02-flash-b1lte.c" "$B1LTE/flash/Kbuild" "$WORK/flash-module/"
	make -j"$(nproc)" O=$KOUT M="$WORK/flash-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp "$WORK/flash-module/s2mpb02-flash-b1lte.ko" "$WORK/essai-modules/"
	# 0.5.1 (décision de x13alx du 2026-12-07) : la lampe entre dans l'image ; le
	# module garde dry=1 par défaut, zlampe-b1lte.service le charge en réel
	if [ -n "$WLAN" ]; then
		cp "$WORK/flash-module/s2mpb02-flash-b1lte.ko" "$WORK/root-modules/"
		FLASH_MODS="s2mpb02-flash-b1lte.ko"
	fi
	ESSAI_MODS="$ESSAI_MODS s2mpb02-flash-b1lte.ko"
fi
# ztOS 0.5.1 (décision de x13alx du 2026-12-07) : le repos et la RTC entrent aussi
# dans OUT/NOM.modules, donc dans l'image, où zrepos-b1lte.service et
# zrtc-b1lte.service les chargent (réels avec /etc/ztos/repos.on et rtc.on,
# coupés par repos.off, rtc.off, zboot.repos, zboot.rtc). zrepos-b1lte : à
# chaque BOOT du profil root. zrtc-b1lte : avec RTC=1 seulement, puisqu'il lui
# faut son nœud du DT. Leurs défauts ne changent pas (dry=1, mode=dry,
# ecrire_heure=0) ; jamais dans l'initramfs.
REPOS_MODS= RTC_MODS= MEM_MODS= CHIEN_MODS=
# RTC du PMIC (ztOS 0.5.1, RTC=1) : zrtc-b1lte n'a besoin que de vmlinux
if [ "$RO" = 1 ]; then
	rm -rf "${WORK:?}/rtc-module"
	mkdir -p "$WORK/rtc-module" "$WORK/essai-modules"
	cp "$B1LTE/rtc/zrtc-b1lte.c" "$B1LTE/rtc/Kbuild" "$WORK/rtc-module/"
	make -j"$(nproc)" O=$KOUT M="$WORK/rtc-module" W=1 modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	grep -n 'zrtc-b1lte.c.*warning:' "$LOG" && { echo "root : zrtc-b1lte.c compile avec des avertissements" >&2; exit 1; }
	cp "$WORK/rtc-module/zrtc-b1lte.ko" "$WORK/essai-modules/"
	ESSAI_MODS="$ESSAI_MODS zrtc-b1lte.ko"
	if [ -n "$WLAN" ]; then
		cp "$WORK/rtc-module/zrtc-b1lte.ko" "$WORK/root-modules/"
		RTC_MODS="zrtc-b1lte.ko"
	fi
fi
# états de repos (REPOS=1, branche repos-051) : zrepos-b1lte, module externe
# (kernel/beyond1lte/repos) qui n'utilise que des symboles de vmlinux ; chargé
# à la main seulement (scripts/seance-repos/repos.sh), dry=1 par défaut.
if [ "$RE" = 1 ] || [ -n "$WLAN" ]; then
	rm -rf "${WORK:?}/repos-module"
	mkdir -p "$WORK/repos-module"
	cp "$B1LTE/repos/zrepos-b1lte.c" "$B1LTE/repos/zrepos-seq.h" "$B1LTE/repos/Kbuild" "$WORK/repos-module/"
	make -j"$(nproc)" O=$KOUT M="$WORK/repos-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	if [ "$RE" = 1 ]; then
		mkdir -p "$WORK/essai-modules"
		cp "$WORK/repos-module/zrepos-b1lte.ko" "$WORK/essai-modules/"
		ESSAI_MODS="$ESSAI_MODS zrepos-b1lte.ko"
	fi
	if [ -n "$WLAN" ]; then
		cp "$WORK/repos-module/zrepos-b1lte.ko" "$WORK/root-modules/"
		REPOS_MODS="zrepos-b1lte.ko"
	fi
fi
# mémoire réservée (0.6, ligne 1.6 ; shell 12, lot 2) :
# zmem-b1lte, module externe (kernel/beyond1lte/memoire), dans chaque BOOT du
# profil root ; chargé seulement par zmem-b1lte.service, avec le témoin
# /var/lib/ztos/memoire.on ; dry=1 par défaut, ni dépendance ni alias.
if [ -n "$WLAN" ]; then
	rm -rf "${WORK:?}/mem-module"
	mkdir -p "$WORK/mem-module"
	cp "$B1LTE/memoire/zmem-b1lte.c" "$B1LTE/memoire/Kbuild" "$WORK/mem-module/"
	make -j"$(nproc)" O=$KOUT M="$WORK/mem-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp "$WORK/mem-module/zmem-b1lte.ko" "$WORK/root-modules/"
	MEM_MODS="zmem-b1lte.ko"
	# 0.6, ligne 1.5, V1 : le pilote du chien de garde (S3C2410_WATCHDOG=m),
	# chargé seulement par zchien-b1lte (témoin chien.on), sur liste noire sinon.
	# Construit ici (2026-12-14, shell 1 : le fragment le copiait sans le
	# construire, absent d'un arbre où il n'avait jamais été demandé).
	make -j"$(nproc)" O=$KOUT drivers/watchdog/s3c2410_wdt.ko >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp "$KOUT/drivers/watchdog/s3c2410_wdt.ko" "$WORK/root-modules/"
	CHIEN_MODS="s3c2410_wdt.ko"
fi
[ -z "$ESSAI_MODS" ] || "${CROSS_COMPILE}strip" --strip-debug "$WORK"/essai-modules/*.ko
# caméra (ztOS 0.5, CAM=1) : le cœur V4L2, puis cam-avant-b1lte (module
# externe, kernel/beyond1lte/camera ; il n'utilise que des symboles de
# vmlinux). Chargés à la main seulement (marche K4, dry=1). ztOS 0.6
# (CAM06=1) : zcam-s5k-b1lte (le capteur de l'ultra grand-angle) avec le même
# cœur. Le Kbuild de la copie ne nomme que les pilotes demandés.
CAM_MODS=
if [ "$CA$CU" != 00 ]; then
	rm -rf "${WORK:?}/cam-module"
	cp -r "$B1LTE/camera" "$WORK/cam-module"
	{ echo '# SPDX-License-Identifier: GPL-2.0-or-later'
	  [ "$CA" = 0 ] || echo 'obj-m += cam-avant-b1lte.o'
	  [ "$CU" = 0 ] || echo 'obj-m += zcam-s5k-b1lte.o'; } > "$WORK/cam-module/Kbuild"
	make -j"$(nproc)" O=$KOUT drivers/media/mc/mc.ko drivers/media/v4l2-core/v4l2-dv-timings.ko \
		drivers/media/v4l2-core/videodev.ko drivers/media/v4l2-core/v4l2-async.ko \
		drivers/media/v4l2-core/v4l2-fwnode.ko >> "$LOG" 2>&1 &&
	make -j"$(nproc)" O=$KOUT M="$WORK/cam-module" modules >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	cp $KOUT/drivers/media/mc/mc.ko $KOUT/drivers/media/v4l2-core/v4l2-dv-timings.ko \
		$KOUT/drivers/media/v4l2-core/videodev.ko $KOUT/drivers/media/v4l2-core/v4l2-async.ko \
		$KOUT/drivers/media/v4l2-core/v4l2-fwnode.ko "$WORK/root-modules/"
	CAM_MODS="mc.ko v4l2-dv-timings.ko videodev.ko v4l2-async.ko v4l2-fwnode.ko"
	if [ "$CA" = 1 ]; then
		cp "$WORK/cam-module/cam-avant-b1lte.ko" "$WORK/root-modules/"
		CAM_MODS="$CAM_MODS cam-avant-b1lte.ko"
	fi
	if [ "$CU" = 1 ]; then
		cp "$WORK/cam-module/zcam-s5k-b1lte.ko" "$WORK/root-modules/"
		CAM_MODS="$CAM_MODS zcam-s5k-b1lte.ko"
	fi
fi
# Bluetooth (ztOS 0.5, BT=1) : modules du noyau, après le son (même raison :
# Module.symvers) ; la dépendance ECDH du cœur (ecdh_generic, ecc, kpp, déjà
# =m dans la configuration de root) avec eux. build-b1lte-image.sh relit que
# chacun ne dépend que du lot.
BT_MODS=
if [ "$BO" = 1 ]; then
	make -j"$(nproc)" O=$KOUT crypto/kpp.ko crypto/ecc.ko crypto/ecdh_generic.ko net/bluetooth/bluetooth.ko \
		drivers/bluetooth/btbcm.ko drivers/bluetooth/hci_uart.ko \
		net/bluetooth/rfcomm/rfcomm.ko net/bluetooth/bnep/bnep.ko drivers/input/misc/uinput.ko >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	# 0.5.3 (BOOT #112) : rfcomm, bnep et uinput pour bluetoothd (chargés à
	# la demande : bt-proto-3, bt-proto-4, /dev/uinput ; aucun n'est en liste noire)
	cp $KOUT/crypto/kpp.ko $KOUT/crypto/ecc.ko $KOUT/crypto/ecdh_generic.ko $KOUT/net/bluetooth/bluetooth.ko \
		$KOUT/drivers/bluetooth/btbcm.ko $KOUT/drivers/bluetooth/hci_uart.ko \
		$KOUT/net/bluetooth/rfcomm/rfcomm.ko $KOUT/net/bluetooth/bnep/bnep.ko $KOUT/drivers/input/misc/uinput.ko \
		"$WORK/root-modules/"
	BT_MODS="bluetooth.ko bnep.ko btbcm.ko ecc.ko ecdh_generic.ko hci_uart.ko kpp.ko rfcomm.ko uinput.ko"
fi
# Vibreur (0.5.2, marche 3, VIBREUR=1) : le PWM du SoC, ff-memless et
# max77693-haptic, en modules ; seul zvib-b1lte les charge (liste noire
# udev). build-b1lte-image.sh relit que chacun ne dépend que du lot.
VIB_MODS=
if [ "$VO" = 1 ]; then
	make -j"$(nproc)" O=$KOUT drivers/pwm/pwm-samsung.ko drivers/input/ff-memless.ko \
		drivers/input/misc/max77693-haptic.ko >> "$LOG" 2>&1 ||
		{ grep -nE '\*\*\*|error:|Error [0-9]|undefined|warning:' "$LOG" | head -40; exit 1; }
	grep -qF 'ztos beyond1lte: MAX77705 drive capped at 75 %' drivers/input/misc/max77693-haptic.c ||
		{ echo "vibreur : plafond de 75 % absent de max77693-haptic.c" >&2; exit 1; }
	cp $KOUT/drivers/pwm/pwm-samsung.ko $KOUT/drivers/input/ff-memless.ko \
		$KOUT/drivers/input/misc/max77693-haptic.ko "$WORK/root-modules/"
	VIB_MODS="pwm-samsung.ko ff-memless.ko max77693-haptic.ko"
fi
# modem (ztOS 0.5.2, MODEM=1, décision de x13alx du 2026-12-12) : zrn-modem-b1lte
# construit par build-modem-b1lte.sh contre CET arbre (sources de BX b05e159,
# nos correctifs, l'overlay du S10 compilé dans le module), dans $WORK, hors
# du dépôt ; il refuse un vermagic autre que celui de ce noyau. Il n'utilise
# que des symboles de vmlinux. zrn_drb (pour la RIL de Samsung) n'est pas pris.
MODEM_MODS=
if [ "$MD" = 1 ] && [ -n "$WLAN" ]; then
	grep -qx 'CONFIG_OF_OVERLAY=y' "$KOUT/.config" || { echo "MODEM=1 : CONFIG_OF_OVERLAY absent" >&2; exit 1; }
	KSRC=$SRC KOUT=$KOUT W=$WORK/modem-b1lte bash "$ROOT/scripts/build-modem-b1lte.sh" >> "$LOG" 2>&1 ||
		{ tail -n 20 "$LOG" >&2; tail -n 40 "$WORK/modem-b1lte/build.log" >&2 || true
			echo "MODEM=1 : build-modem-b1lte.sh en échec" >&2; exit 1; }
	cp "$WORK/modem-b1lte/out/zrn-modem-b1lte.ko" "$WORK/root-modules/"
	MODEM_MODS="zrn-modem-b1lte.ko"
fi
ROOT_MODS="$WLAN_MODS $GPU_MODS $SON_MODS $BT_MODS $VIB_MODS $CAM_MODS $REPOS_MODS $RTC_MODS $FLASH_MODS $MODEM_MODS"
# 0.6, shell 12 : la mémoire et le chien de garde, sur une ligne à eux (la
# ligne du dessus est relue telle quelle par test-version-b1lte.sh)
ROOT_MODS="$ROOT_MODS $MEM_MODS $CHIEN_MODS"
[ -z "$WLAN" ] || "${CROSS_COMPILE}strip" --strip-debug "$WORK"/root-modules/*.ko
"${CROSS_COMPILE}strip" --strip-debug "$MODS"/*.ko
cat >> "$LIST" <<EOF
dir /lib 0755 0 0
dir /lib/modules 0755 0 0
dir /lib/modules/zboot 0755 0 0
file /etc/zboot/pre-usb $B1LTE/pre-usb.sh 0644 0 0
file /lib/modules/zboot/order $MODS/order 0644 0 0
EOF
for m in $ALL_MODS $DECON_MODS $UFS_MODS; do
	echo "file /lib/modules/zboot/$m $MODS/$m 0644 0 0" >> "$LIST"
done
if [ -n "$VERROU" ]; then
	echo "dir /lib/zboot 0755 0 0" >> "$LIST"
	echo "file /lib/zboot/verrou.img.gz $WORK/verrou.img.gz 0644 0 0" >> "$LIST"
	grep -q 'ufs-exynos9820' "$LIST" && { echo "verrouram : module UFS present" >&2; exit 1; }
fi
grep -q '/lib/zboot/verrou.img.gz ' "$LIST" && [ "$PROFILE" != verrouram ] &&
	{ echo "verrou.img.gz hors du profil verrouram" >&2; exit 1; }
make -j"$(nproc)" O=$KOUT Image dtbs >> "$LOG" 2>&1 ||
	{ grep -nE '\*\*\*|error:|Error [0-9]|undefined reference' "$LOG" | head -40; exit 1; }
IMAGE=$SRC/$KOUT/arch/arm64/boot/Image
DTB=$SRC/$KOUT/arch/arm64/boot/dts/exynos/exynos9820-beyond1lte.dtb
ls -l "$IMAGE" "$DTB"
# le DTB construit, relu : reboot-mode (INFORM3) et restart (SWRESET, selon SW)
DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_redemarrage "$DTB" "$SW" || exit 1
# PERIC0 et PERIC1 : désactivés, ou actifs (PERIC=1) sans autre consommateur
# que ceux du hub (HUB=1), du flash (FLASH=1) et du Bluetooth (BT=1) ; CAM=1 : relu sans ce que la
# caméra ajoute (dtb_sans_cam ; le phandle de gpg4 reste avec HUB=1, celui de gpg2 avec BT=1)
DTBP=$DTB
[ "$CA" = 0 ] || { dtb_sans_cam "$DTB" "$WORK/sans-cam.dtb" "$HO" "$BO" || exit 1; DTBP=$WORK/sans-cam.dtb; }
[ "$CU" = 0 ] || { dtb_sans_cam06 "$DTBP" "$WORK/sans-cam06.dtb" "$HO" || exit 1; DTBP=$WORK/sans-cam06.dtb; }
controle_dtb_peric "$DTBP" "$PE" "$HO" "$FO" "$BO" "$VO" || exit 1
# SPI17 et le hub, le bus du flash et le S2MPB02 : absents, ou tels que leurs
# dtsi les posent
controle_dtb_hub "$DTB" "$HO" "${HUB_SPI_HZ:-}" || exit 1
controle_dtb_flash "$DTB" "$FO" "${FLASH_I2C_HZ:-}" "$RAILS" || exit 1
# caméra avant : absente, ou (CAM=1) telle que exynos9820-beyond1lte-cam.dtsi la pose
controle_dtb_cam "$DTB" "$CA" "${CAM_I2C_HZ:-}" || exit 1
# ultra grand-angle : absent, ou (CAM06=1) tel que exynos9820-beyond1lte-cam-ugA.dtsi le pose
controle_dtb_cam06 "$DTB" "$CU" "${CAM_I2C1_HZ:-}" || exit 1
# UART_BT : absent, ou (BT=1) tel que exynos9820-beyond1lte-bt.dtsi le pose
controle_dtb_bt "$DTB" "$BO" "${BT_UART_HZ:-}" "$BV" || exit 1
# RTC du PMIC : absente, ou (RTC=1) telle que exynos9820-beyond1lte-rtc.dtsi la pose
DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_rtc "$DTB" "$RO" || exit 1
# MAX77705 : aucun nœud, ou (MAX77705=1) le cœur et la jauge seulement
DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_max77705 "$DTB" "$MO" "$VO" || exit 1
# vibreur : rien, ou (VIBREUR=1) tel que exynos9820-beyond1lte-vibreur.dtsi le pose
controle_dtb_vibreur "$DTB" "$VO" || exit 1
# TMU du SoC : absent, ou (TMU=1) tel que exynos9820-beyond1lte-tmu.dtsi le pose
DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_tmu "$DTB" "$TM" || exit 1
DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_tmu110 "$DTB" "$T110" "$TM" || exit 1

echo "=== uniLoader ==="
[ "$(git -C "$UNILOADER" rev-parse HEAD)" = "$UNILOADER_COMMIT" ] ||
	{ echo "uniLoader n'est pas au commit $UNILOADER_COMMIT" >&2; exit 1; }
STAGE=$WORK/uniloader-stage
rm -rf "$STAGE"
cp -r "$UNILOADER" "$STAGE"
rm -rf "$STAGE/.git"
python3 -I "$ROOT/scripts/uniloader-failsafe-b1lte.py" "$STAGE/board/samsung/board-beyond1lte.c" "$INFORM3"
mkdir -p "$STAGE/blob"
cp "$IMAGE" "$STAGE/blob/Image"
cp "$DTB" "$STAGE/blob/dtb"
printf '' | gzip -n > "$STAGE/blob/ramdisk"	# 20 octets, comme beyondx
(
	cd "$STAGE"
	make ARCH=aarch64 CROSS_COMPILE=$CROSS_COMPILE beyond1lte_defconfig
	make ARCH=aarch64 CROSS_COMPILE=$CROSS_COMPILE -j"$(nproc)"
) > "$WORK/uniloader-build.log" 2>&1 || { tail -n 30 "$WORK/uniloader-build.log"; exit 1; }
ls -l "$STAGE/uniLoader"

echo "=== image boot ==="
IMG=$OUT/$NAME.img
rm -f "$IMG"
python3 -I "$ROOT/scripts/mkboot-v1.py" --ref "$REF" --kernel "$STAGE/uniLoader" \
	--cmdline "console=tty0" -o "$IMG"
size=$(stat -c %s "$IMG")
[ "$size" -le "$BOOT_PART_SIZE" ] ||
	{ echo "image trop grande : $size > $BOOT_PART_SIZE" >&2; exit 1; }
KREL=$(cat "$SRC/$KOUT/include/config/kernel.release")
# la version tirée du noyau construit : Linux de l'arbre + le suffixe de
# VERSION, et la bannière de l'image elle-même (version, x13alx@ztos, #N)
[ "$KREL" = "$KVER$ZTOS_KSUFFIX" ] || { echo "$PROFILE : version du noyau $KREL (attendu $KVER$ZTOS_KSUFFIX)" >&2; exit 1; }
ztos_banniere "$IMG" "$KREL" "$KBUILD_BUILD_VERSION" ||
	{ echo "$PROFILE : bannière de l'image différente de $KREL #$KBUILD_BUILD_VERSION (x13alx@ztos)" >&2; exit 1; }
echo "$KREL #$KBUILD_BUILD_VERSION" > "$OUT/$NAME.kernel"
# root : les modules Wi-Fi et GPU à côté de l'image, pour build-b1lte-image.sh
# --modules ; chacun doit porter la version de CE noyau (vermagic) et ne
# jamais être dans l'initramfs. Le dossier dit aussi le numéro du noyau et
# l'empreinte de l'image BOOT qui va avec.
if [ -n "$WLAN" ]; then
	grep -qE 'pcie-exynos9820|brcmfmac|cfg80211|brcmutil|panfrost|gpu-sched|soundcore|snd|i2c-algo-bit|/mc\.ko|videodev|v4l2-|cam-avant|bluetooth|btbcm|hci_uart|ecdh_generic|industrialio|kfifo_buf' "$LIST" &&
		{ echo "root : module Wi-Fi, GPU, son, caméra, IIO ou Bluetooth dans l'initramfs" >&2; exit 1; }
	WM=$OUT/$NAME.modules
	rm -rf "${WM:?}"
	mkdir -p "$WM"
	for m in $ROOT_MODS; do
		cp "$WORK/root-modules/$m" "$WM/"
		vm=$(modinfo -F vermagic "$WM/$m")
		case "$vm" in "$KREL "*) ;; *) echo "root : $m : vermagic « $vm »" >&2; exit 1 ;; esac
	done
	# 0.5.1 : le repos et la RTC de l'image gardent leurs défauts (simulation)
	if [ -n "$REPOS_MODS" ]; then
		modinfo -F parm "$WM/zrepos-b1lte.ko" | grep -q '^dry:1 (default): ' &&
			modinfo -F parm "$WM/zrepos-b1lte.ko" | grep -q '^cpus:.*default 0x04' &&
			[ -z "$(modinfo -F depends "$WM/zrepos-b1lte.ko")" ] &&
			[ -z "$(modinfo -F alias "$WM/zrepos-b1lte.ko")" ] ||
			{ echo "root : zrepos-b1lte.ko (image) sans dry ni cpus=0x04 par défaut, avec une dépendance ou un alias" >&2; exit 1; }
	fi
	if [ -n "$RTC_MODS" ]; then
		modinfo -F parm "$WM/zrtc-b1lte.ko" | grep -q '^mode:.*dry (default' &&
			modinfo -F parm "$WM/zrtc-b1lte.ko" | grep -q '^ecrire_heure:.*(default 0' &&
			[ -z "$(modinfo -F depends "$WM/zrtc-b1lte.ko")" ] ||
			{ echo "root : zrtc-b1lte.ko (image) sans mode dry ni ecrire_heure=0 par défaut, ou avec une dépendance" >&2; exit 1; }
	fi
	# 0.6 : zmem-b1lte de l'image en simulation par défaut, chargé seulement
	# par son service (pas d'alias : udev ne le charge jamais)
	if [ -n "$MEM_MODS" ]; then
		modinfo -F parm "$WM/zmem-b1lte.ko" | grep -q '^dry:1 (défaut)' &&
			[ -z "$(modinfo -F depends "$WM/zmem-b1lte.ko")" ] &&
			[ -z "$(modinfo -F alias "$WM/zmem-b1lte.ko")" ] ||
			{ echo "root : zmem-b1lte.ko (image) sans dry=1 par défaut, avec une dépendance ou un alias" >&2; exit 1; }
	fi
	if [ -n "$CHIEN_MODS" ]; then
		# s3c2410_wdt : notre compatible (scripts/patch-wdt-exynos9820.py) et
		# tmr_atboot à 0 par défaut (chargé autrement qu'avec tmr_atboot=1, il
		# arrêterait le chien de garde d'uniLoader : d'où la liste noire)
		modinfo -F alias "$WM/s3c2410_wdt.ko" | grep -q 'samsung,exynos9820-wdt' &&
			modinfo -F parm "$WM/s3c2410_wdt.ko" | grep -q -E '^tmr_atboot:.*default=\(?0\)?[^0-9]' ||
			{ echo "root : s3c2410_wdt.ko sans samsung,exynos9820-wdt ou sans tmr_atboot=0 par défaut" >&2; exit 1; }
	fi
	if [ -n "$FLASH_MODS" ]; then
		modinfo -F parm "$WM/s2mpb02-flash-b1lte.ko" | grep -q '^dry:.*(default 1)' &&
			[ -z "$(modinfo -F depends "$WM/s2mpb02-flash-b1lte.ko")" ] ||
			{ echo "root : s2mpb02-flash-b1lte.ko (image) sans dry=1 par défaut, ou avec une dépendance" >&2; exit 1; }
	fi
	if [ -n "$MODEM_MODS" ]; then
		modinfo -F parm "$WM/zrn-modem-b1lte.ko" | grep -q '^sim:1 (default): ' &&
			modinfo -F parm "$WM/zrn-modem-b1lte.ko" | grep -q '^sys_rev:.*none: the CP is not started' ||
			{ echo "root : zrn-modem-b1lte.ko (image) sans sim=1 par défaut, ou sans sys_rev (correctif 0002)" >&2; exit 1; }
	fi
	modinfo -F parm "$WM/pcie-exynos9820.ko" | grep -q '^dry:1 (default)' ||
		{ echo "root : pcie-exynos9820.ko sans paramètre dry" >&2; exit 1; }
	modinfo -F parm "$WM/panfrost.ko" | grep -q '^dry:1 (default)' ||
		{ echo "root : panfrost.ko sans paramètre dry" >&2; exit 1; }
	[ "$(modinfo -F depends "$WM/panfrost.ko")" = gpu-sched ] ||
		{ echo "root : panfrost.ko dépend d'autre chose que gpu-sched" >&2; exit 1; }
	modinfo -F alias "$WM/panfrost.ko" | grep -qF 'Csamsung,exynos9820-mali' ||
		{ echo "root : panfrost.ko sans le compatible samsung,exynos9820-mali" >&2; exit 1; }
	# son : le pilote réel par défaut (dry=0, décision 3), vol_max obligatoire,
	# et rien d'autre que le cœur du son et i2c-algo-bit sous lui
	modinfo -F parm "$WM/snd-zrn-abox-b1lte.ko" | grep -q '^dry:0: real (default)' ||
		{ echo "root : snd-zrn-abox-b1lte.ko sans dry=0 par défaut" >&2; exit 1; }
	modinfo -F parm "$WM/snd-zrn-abox-b1lte.ko" | grep -q '^vol_max:.*required' ||
		{ echo "root : snd-zrn-abox-b1lte.ko sans vol_max obligatoire" >&2; exit 1; }
	modinfo -F parm "$WM/snd-zrn-abox-b1lte.ko" | grep -q '^vol_cap:.*only lowered' ||
		{ echo "root : snd-zrn-abox-b1lte.ko sans vol_cap (ztOS 0.4.1)" >&2; exit 1; }
	dep=$(modinfo -F depends "$WM/snd-zrn-abox-b1lte.ko" | tr ',_' '\n-' | grep . | sort | tr '\n' ' ')
	[ "$dep" = "i2c-algo-bit snd snd-pcm " ] ||
		{ echo "root : snd-zrn-abox-b1lte.ko dépend de « $dep », attendu i2c-algo-bit snd snd-pcm" >&2; exit 1; }
	# caméra (CAM=1) : dry=1 par défaut, le compatible du dtsi, aucune
	# dépendance (les alimentations sont des régulateurs du pilote du
	# S2MPB02, liés par le DT, pas par un symbole)
	if [ "$CA" = 1 ]; then
		modinfo -F parm "$WM/cam-avant-b1lte.ko" | grep -q '^dry:.*(default 1)' ||
			{ echo "root : cam-avant-b1lte.ko sans dry=1 par défaut" >&2; exit 1; }
		modinfo -F alias "$WM/cam-avant-b1lte.ko" | grep -qF 'Cztos,beyond1lte-cam-avant' ||
			{ echo "root : cam-avant-b1lte.ko sans le compatible ztos,beyond1lte-cam-avant" >&2; exit 1; }
		[ -z "$(modinfo -F depends "$WM/cam-avant-b1lte.ko")" ] ||
			{ echo "root : cam-avant-b1lte.ko dépend d'un autre module" >&2; exit 1; }
	fi
	# ultra grand-angle (CAM06=1) : dry=1 par défaut, le compatible du dtsi,
	# des dépendances prises dans le cœur V4L2 du lot seulement ; ses tables
	if [ "$CU" = 1 ]; then
		modinfo -F parm "$WM/zcam-s5k-b1lte.ko" | grep -q '^dry:.*(default 1)' ||
			{ echo "root : zcam-s5k-b1lte.ko sans dry=1 par défaut" >&2; exit 1; }
		modinfo -F alias "$WM/zcam-s5k-b1lte.ko" | grep -qF 'Csamsung,s5k3p9' ||
			{ echo "root : zcam-s5k-b1lte.ko sans le compatible samsung,s5k3p9" >&2; exit 1; }
		dep=$(modinfo -F depends "$WM/zcam-s5k-b1lte.ko" | tr ',' '\n' | grep -vxE 'mc|videodev|v4l2-async|v4l2-fwnode' || true)
		[ -z "$dep" ] || { echo "root : zcam-s5k-b1lte.ko dépend de « $dep », hors du cœur V4L2 du lot" >&2; exit 1; }
		mkdir -p "$WM/firmware/ztos"
		cp "$WORK/s5k3p9-b1lte.bin" "$WM/firmware/ztos/"
		# provenance (06-camera.md section 8) : l'image la pose dans
		# /usr/share/licenses/ztos-camera/, controle_tables_cam la relit
		printf '%s\n' "ztOS : tables de registres du S5K3P9 (ultra grand-angle), faites par scripts/mk-s5k-tables.py" \
			"source : Samsung Electronics, noyau Exynos 9820 (GPL-2.0), commit a412cfa" \
			"fichier : drivers/media/platform/exynos/fimc-is2/sensor/module_framework/cis/fimc-is-cis-3p9-setA.h" \
			"sha256 de la source : $(sha256sum < "$WORK/s5k3p9-setA.h" | cut -d' ' -f1)" \
			"sha256 des tables : $(sha256sum < "$WORK/s5k3p9-b1lte.bin" | cut -d' ' -f1)" \
			"licence : GPL-2.0, celle de la source" > "$WM/firmware/ztos/s5k3p9-b1lte.source"
	fi
	# ztOS 0.4.1 : les index pour le depmod de l'image (sans eux, il prévient
	# à chaque passage). modules.builtin et modules.builtin.modinfo : ceux du
	# noyau construit (faits avec vmlinux). modules.order : écrit ici, car
	# les modules sont construits un par un (jamais « make modules », qui
	# l'écrirait) ; un chemin par module, tel qu'installé dans l'image
	# (extra/X.ko), dans l'ordre Wi-Fi, GPU, son.
	KIDX="modules.order modules.builtin modules.builtin.modinfo"
	for f in modules.builtin modules.builtin.modinfo; do
		[ -s "$SRC/$KOUT/$f" ] || { echo "root : $KOUT/$f absent ou vide" >&2; exit 1; }
		cp "$SRC/$KOUT/$f" "$WM/"
	done
	for m in $ROOT_MODS; do echo "extra/$m"; done > "$WM/modules.order"
	echo "$KREL" > "$WM/kernel.release"
	echo "$KBUILD_BUILD_VERSION" > "$WM/kernel.build"
	sha256sum < "$IMG" | cut -d' ' -f1 > "$WM/boot.sha256"
	(cd "$WM" && sha256sum $ROOT_MODS $KIDX kernel.release kernel.build boot.sha256 > SHA256SUMS && cat SHA256SUMS)
	[ "$CU" = 0 ] || (cd "$WM" && sha256sum firmware/ztos/s5k3p9-b1lte.bin firmware/ztos/s5k3p9-b1lte.source | tee -a SHA256SUMS)
fi
# Hub et flash (ztOS 0.5) : OUT/NOM.essai, à côté de l'image, que
# build-b1lte-image.sh n'installe pas : chacun porte la version de CE noyau,
# dry=1 par défaut, et ne dépend que du lot.
if [ -n "$ESSAI_MODS" ]; then
	grep -qE 'industrialio|kfifo_buf|bcm4775|s2mpb02|zrtc' "$LIST" &&
		{ echo "root : module du hub, du flash ou de la RTC dans l'initramfs" >&2; exit 1; }
	grep -q 'zrepos' "$LIST" && { echo "root : module de repos dans l'initramfs" >&2; exit 1; }
	EM=$OUT/$NAME.essai
	rm -rf "${EM:?}"
	mkdir -p "$EM"
	for m in $ESSAI_MODS; do
		cp "$WORK/essai-modules/$m" "$EM/"
		vm=$(modinfo -F vermagic "$EM/$m")
		case "$vm" in "$KREL "*) ;; *) echo "root : $m : vermagic « $vm »" >&2; exit 1 ;; esac
		for d in $(modinfo -F depends "$EM/$m" | tr ',' ' '); do
			case " $ESSAI_MODS " in *" $d.ko "*) ;; *) echo "root : $m dépend de $d, hors du lot" >&2; exit 1 ;; esac
		done
	done
	if [ "$HO" = 1 ]; then
		modinfo -F parm "$EM/bcm4775-shub.ko" | grep -q '^dry:.*(default 1)' &&
			modinfo -F parm "$EM/bcm4775-shub.ko" | grep -q '^gnss:.*(default 0)' &&
			modinfo -F alias "$EM/bcm4775-shub.ko" | grep -qF 'Cbrcm,bcm4775-shub' ||
			{ echo "root : bcm4775-shub.ko sans dry=1 et gnss=0 par défaut, ou sans brcm,bcm4775-shub" >&2; exit 1; }
	fi
	if [ "$FO" = 1 ]; then
		modinfo -F parm "$EM/s2mpb02-flash-b1lte.ko" | grep -q '^dry:.*(default 1)' &&
			modinfo -F alias "$EM/s2mpb02-flash-b1lte.ko" | grep -qF 'Cztos,beyond1lte-s2mpb02-flash' &&
			[ -z "$(modinfo -F depends "$EM/s2mpb02-flash-b1lte.ko")" ] ||
			{ echo "root : s2mpb02-flash-b1lte.ko sans dry=1 par défaut, sans son compatible, ou avec une dépendance" >&2; exit 1; }
	fi
	if [ "$RO" = 1 ]; then
		modinfo -F parm "$EM/zrtc-b1lte.ko" | grep -q '^mode:.*dry (default' &&
			modinfo -F parm "$EM/zrtc-b1lte.ko" | grep -q '^ecrire_heure:.*(default 0' &&
			modinfo -F alias "$EM/zrtc-b1lte.ko" | grep -qF 'Cztos,beyond1lte-s2mps19-rtc' &&
			[ -z "$(modinfo -F depends "$EM/zrtc-b1lte.ko")" ] ||
			{ echo "root : zrtc-b1lte.ko sans mode dry ni ecrire_heure=0 par défaut, sans son compatible, ou avec une dépendance" >&2; exit 1; }
	fi
	if [ "$RE" = 1 ]; then
		modinfo -F parm "$EM/zrepos-b1lte.ko" | grep -q '^dry:1 (default): ' &&
			modinfo -F parm "$EM/zrepos-b1lte.ko" | grep -q '^cpus:.*default 0x04' &&
			[ -z "$(modinfo -F depends "$EM/zrepos-b1lte.ko")" ] &&
			[ -z "$(modinfo -F alias "$EM/zrepos-b1lte.ko")" ] ||
			{ echo "root : zrepos-b1lte.ko sans dry ni cpus=0x04 par défaut, avec une dépendance ou un alias" >&2; exit 1; }
	fi
	echo "$KREL" > "$EM/kernel.release"
	sha256sum < "$IMG" | cut -d' ' -f1 > "$EM/boot.sha256"
	(cd "$EM" && sha256sum $ESSAI_MODS kernel.release boot.sha256 > SHA256SUMS && cat SHA256SUMS)
fi
cp "$SRC/$KOUT/.config" "$OUT/$NAME.config"
cp "$E/$DTS" "$OUT/$NAME.dts"
cp "$DTB" "$OUT/$NAME.dtb"
echo "$CMDLINE" > "$OUT/$NAME.cmdline"
cp "$LIST" "$OUT/$NAME.initramfs.list"
# recoveryram : l'uniLoader (noyau, DTB, initramfs), pour l'image de RECOVERY
# (mkrecovery-b1lte.py faire --kernel OUT/NOM.uniloader, puis avbtool)
if [ -n "$ZREC" ]; then
	cp "$STAGE/uniLoader" "$OUT/$NAME.uniloader"
	(cd "$OUT" && sha256sum "$NAME.uniloader" > "$NAME.uniloader.sha256" && cat "$NAME.uniloader.sha256")
fi
(cd "$OUT" && sha256sum "$NAME.img" > "$NAME.img.sha256" && cat "$NAME.img.sha256")
echo "taille : $size octets sur $BOOT_PART_SIZE (partition BOOT), $(( size * 100 / BOOT_PART_SIZE )) %"
echo "BUILD_OK $IMG"
