#!/bin/bash
# build-essai-051 : le BOOT d'essai unique de la 0.5.1 (b1lte-root-051-essai),
# pour toutes les séances de la 0.5 (docs/seances/boot-unique-051.md). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06.
#
#   FLASH_I2C_HZ=… HUB_SPI_HZ=… BT_UART_HZ=… CAM_I2C_HZ=… \
#   KREL=7.3.7-ztos0.5-beyond1lte scripts/build-essai-051.sh [construire]
#
#   scripts/build-essai-051.sh /mnt/a/Projets/ztos-device-samsung-beyond1lte/releves/seance-recue/valeurs.txt [construire]
#       les cinq valeurs lues par zseance (docs/seances/seance-auto.md), telles quelles ;
#       refus si une lecture n'est pas conforme (LECTURES=) ou si FIN manque
#
# Les quatre horloges se LISENT sur le téléphone (BOOT #73), jamais devinées :
#   FLASH_I2C_HZ, HUB_SPI_HZ   capteurs.sh avant  (~/capteurs.txt)
#   BT_UART_HZ                 bt.sh horloge      (~/bt-horloge.txt)
#   CAM_I2C_HZ                 camera.sh avant    (~/camera.txt)
# KREL : uname -r du téléphone. Le BOOT doit porter CE nom, sinon aucun module
# de la racine (Wi-Fi, GPU, son) ne se charge. VERSION du dépôt peut être en
# avance (0.5.1) : elle n'est pas modifiée, un VERSION temporaire est passé à
# version.sh.
# Sans « construire » : contrôles et commande affichée, rien n'est construit.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd)
NOM=b1lte-root-051-essai
non() { echo "build-essai-051 : $*" >&2; exit 1; }
case ${1:-} in */*.txt | *.txt)
	[ -r "$1" ] && [ "$(tail -n 1 "$1")" = FIN ] || non "$1 illisible ou incomplet (FIN absent)"
	# seulement ces clés, une fois chacune ; jamais exécuté
	for v in FLASH_I2C_HZ HUB_SPI_HZ BT_UART_HZ CAM_I2C_HZ KREL LECTURES; do
		[ "$(grep -c "^$v=" "$1")" = 1 ] || non "$1 : $v absent ou en double"
		printf -v "$v" %s "$(sed -n "s/^$v=//p" "$1")"
	done
	[ "$LECTURES" = conforme ] || non "lecture pas conforme : ${LECTURES:0:20} (décision de x13alx)"
	shift ;;
esac
case ${1:-} in '' | construire) ;; *) non "argument « ${1:0:20} » (rien, ou construire)" ;; esac
for v in FLASH_I2C_HZ HUB_SPI_HZ BT_UART_HZ CAM_I2C_HZ; do
	x=${!v:-}
	[[ $x =~ ^[1-9][0-9]{6,8}$ ]] && [ "$x" -le 400000000 ] ||
		non "$v « ${x:0:20} » absent ou hors de 1000000..400000000 : à lire sur le téléphone"
done
[[ ${KREL:-} =~ ^7\.3\.7-ztos([0-9]+(\.[0-9]+){1,2})-beyond1lte$ ]] ||
	non "KREL « ${KREL:0:40} » : uname -r du téléphone attendu (7.3.7-ztos…-beyond1lte)"
ver=${BASH_REMATCH[1]}
grep -q '^choix_repos()' "$R/scripts/build-boot-b1lte.sh" || non "REPOS=1 inconnu de build-boot (repos-051 pas encore fusionnée)"
grep -q 'module_param(amps_kept' "$R/kernel/beyond1lte/son/snd-zrn-abox-b1lte.c" ||
	non "module du son sans la correction de la veille (systeme-05 pas encore fusionnée)"
for v in VEILLE AFC; do [ -z "${!v:-}" ] || non "$v : remplacé par les fichiers de séance"; done
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
printf 'ZTOS_VERSION=%s\nZTOS_STAGE=alpha\n' "$ver" > "$T/VERSION"
export FLASH_I2C_HZ HUB_SPI_HZ BT_UART_HZ CAM_I2C_HZ ZTOS_VERSION_FILE=$T/VERSION
export PERIC=1 FLASH=1 HUB=1 BT=1 RTC=1 CAM=1 REPOS=1 ESSAI051=1
# BINDER=1 (voie V2 du modem) et USI10=off passent tels quels à build-boot
case ${BINDER:-0} in 0 | 1) export BINDER=${BINDER:-0} ;; *) non "BINDER « ${BINDER:0:20} » (0 ou 1)" ;; esac
case ${USI10:-} in '' ) ;; off) export USI10 ;; *) non "USI10 « ${USI10:0:20} » (vide, ou off)" ;; esac
echo "BINDER=$BINDER${USI10:+ USI10=$USI10}"
echo "ESSAI051=1 PERIC=1 FLASH=1 FLASH_I2C_HZ=$FLASH_I2C_HZ HUB=1 HUB_SPI_HZ=$HUB_SPI_HZ BT=1 BT_UART_HZ=$BT_UART_HZ RTC=1 CAM=1 CAM_I2C_HZ=$CAM_I2C_HZ REPOS=1 (version $ver) scripts/build-boot-b1lte.sh $NOM root"
[ "${1:-}" = construire ] || { echo "rien n'est construit (argument « construire » absent)"; exit 0; }
"$R/scripts/build-boot-b1lte.sh" "$NOM" root
