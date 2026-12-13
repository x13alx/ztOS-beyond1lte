#!/bin/sh
# /etc/zboot/rescue-ui du profil recovery de scripts/build-boot-b1lte.sh
# (ztOS beyond1lte, 2026-12-12 ; docs/recovery/plan-de-construction.md,
# section 14) : la recovery complète, avec le stockage.
#
# Lancé par rescue() de initramfs/init à la place du shell de tty0. Charge
# le pilote de l'UFS par « zufs » : chaque disque et chaque partition est en
# lecture seule dès son apparition. Seuls « zflash ecrire-system »
# (partition system) et « zdata » (partition userdata) ouvrent ensuite UNE
# partition, le temps de leur travail, après le mot de confirmation saisi
# sur l'écran.
#
# Section 15, point 4 (2026-12-12) : « zsysver » lit la version du système
# installé (partition system, EROFS, montée en lecture seule puis démontée
# aussitôt) pour le titre. Pas de version : la recovery démarre sans. Si le
# démontage est refusé (code 3), la recovery démarre sans stockage : rien
# n'écrit dans une partition restée montée.
#
# Si le stockage ne répond pas, la recovery démarre quand même, en mode sans
# stockage : redémarrer, éteindre et le mode téléchargement restent
# possibles, l'installation et la remise à zéro échouent et l'écran le dit.
if /bin/zufs > /run/zufs-recovery.log 2>&1; then
	/bin/zsysver /run/zr-systeme > /run/zsysver.log 2>&1
	case $? in
	0) exec /bin/zrecovery --systeme /run/zr-systeme >> /run/zrecovery.log 2>&1 ;;
	3) echo "zrecovery-ui : system reste monte, mode sans stockage" >> /run/zrecovery.log
	   exec /bin/zrecovery --sans-stockage >> /run/zrecovery.log 2>&1 ;;
	esac
	exec /bin/zrecovery >> /run/zrecovery.log 2>&1
fi
echo "zrecovery-ui : zufs a echoue, mode sans stockage" >> /run/zrecovery.log
exec /bin/zrecovery --sans-stockage >> /run/zrecovery.log 2>&1
