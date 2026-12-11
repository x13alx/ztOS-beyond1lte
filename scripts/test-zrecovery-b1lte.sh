#!/bin/bash
# test-zrecovery-b1lte : zrecovery, le programme d'écran de la recovery de ztOS,
# en variante « image », sur le PC (gcc du PC, pas de téléphone, pas de qemu).
# Écrit pour ztOS beyond1lte, 2026-12-11 (docs/recovery/plan-de-construction.md,
# marches 1 et 2).
#
#   scripts/test-zrecovery-b1lte.sh                 les contrôles (quelques secondes)
#   scripts/test-zrecovery-b1lte.sh --images DIR    en plus, les 36 écrans en PNG dans DIR
#                                                   (780 x 1688, ceux de la documentation)
#
# Contrôles :
#   - textes.json complet dans les six langues, tout texte du programme présent,
#     aucun texte inutilisé (mktextes.py) ; trois fautes semées sont refusées ;
#   - compilation sans avertissement ;
#   - scénario de navigation : tactile, touches, mot de confirmation, clavier de
#     chaque langue (zrecovery-image scenario) ;
#   - les 36 écrans se dessinent à la taille du téléphone (1440 x 3040) ;
#   - lecture du système (zr-sys.c) contre un arbre de fichiers d'exemple : carte,
#     puces, mémoire, stockage cherché par le nom de la partition, Wi-Fi, version
#     du système, dernière version notée, et rien d'inventé quand rien n'est lisible.
# Sortie : lignes « OK » / « KO », puis ZRECOVERY_OK ou ZRECOVERY_KO (code 1).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
R=$SRC/kernel/beyond1lte/recovery
IMAGES=
case ${1:-} in
"") ;;
--images) IMAGES=${2:?--images DIR}; [ $# = 2 ] || { echo "usage : $0 [--images DIR]" >&2; exit 2; } ;;
*) echo "usage : $0 [--images DIR]" >&2; exit 2 ;;
esac
T=$(mktemp -d "${TMPDIR:-/tmp}/zrecovery.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
ko=0
ok() { echo "OK $*"; }
bad() { echo "KO $*"; ko=1; }

# 1. textes
if python3 -I "$R/mktextes.py" "$R/textes.json" "$T/s.c" "$R/zr-ui.c" "$R/zr-image.c" > "$T/textes.log" 2>&1; then
	ok "textes : $(tail -n 1 "$T/textes.log")"
else
	bad "textes : $(head -n 3 "$T/textes.log")"
fi
semer() { # NOM SCRIPT-PYTHON : une faute dans une copie de textes.json doit être refusée
	python3 -I -c "
import json,sys
d=json.load(open(sys.argv[1],encoding='utf-8'))
$2
json.dump(d,open(sys.argv[2],'w',encoding='utf-8'),ensure_ascii=False)" "$R/textes.json" "$T/faute.json"
	if python3 -I "$R/mktextes.py" "$T/faute.json" "$T/f.c" "$R/zr-ui.c" "$R/zr-image.c" > "$T/faute.log" 2>&1; then
		bad "faute semée acceptée : $1"
	else
		ok "faute semée refusée : $1"
	fi
}
semer "une langue manque pour un texte" "del d['retour']['it']"
semer "un texte du programme manque" "del d['annuler']"
semer "un texte n'est demandé nulle part" "d['texte en trop']={l:'x' for l in ('en','de','it','es','pt')}"

# 2. compilation, sans avertissement
if make -s -C "$R" B="$T/build" CFLAGS="-std=gnu11 -O2 -Wall -Wextra -Werror" > "$T/make.log" 2>&1; then
	ok "compilation sans avertissement"
else
	bad "compilation : $(grep -m 3 -E 'error|warning' "$T/make.log" || tail -n 3 "$T/make.log")"
	echo ZRECOVERY_KO; exit 1
fi

# 3. scénario
if "$T/build/zrecovery-image" scenario > "$T/scenario.log" 2>&1; then
	ok "scénario : $(grep -c '^  ok' "$T/scenario.log") étapes"
else
	bad "scénario : $(grep -m 5 FAIL "$T/scenario.log" || tail -n 2 "$T/scenario.log")"
fi

# 4. les écrans à la taille du téléphone
if "$T/build/zrecovery-image" screens "$T/tel" 1440 3040 > "$T/tel.log" 2>&1 &&
   [ "$(find "$T/tel" -name '*.ppm' -size +12000k | wc -l)" = 36 ]; then
	ok "36 écrans dessinés en 1440 x 3040"
else
	bad "écrans en 1440 x 3040 : $(tail -n 2 "$T/tel.log")"
fi

# 5. lecture du système, contre un arbre d'exemple (valeurs inventées pour l'essai)
A=$T/arbre
mkdir -p "$A/proc/device-tree/soc/ufs@13100000" "$A/proc/device-tree/soc/gpu@18500000" "$A/proc/device-tree/acpm/rtc" \
	"$A/proc/sys/kernel" "$A/sys/class/block/sda31" "$A/sys/class/block/sda1" "$A/sys/class/block/sdb7" \
	"$A/sys/block/sda/device" "$A/sys/block/sdb/device" "$A/sys/bus/pci/devices/0000:01:00.0" "$A/systeme/etc" "$A/etat" "$A/vide"
printf 'Samsung Galaxy S10 (SM-G973F)\0' > "$A/proc/device-tree/model"
printf 'samsung,beyond1lte\0samsung,exynos9820\0' > "$A/proc/device-tree/compatible"
printf 'samsung,exynos9820-ufs\0' > "$A/proc/device-tree/soc/ufs@13100000/compatible"
printf 'samsung,exynos9820-mali\0arm,mali-bifrost\0' > "$A/proc/device-tree/soc/gpu@18500000/compatible"
printf 'ztos,beyond1lte-s2mps19-rtc\0' > "$A/proc/device-tree/acpm/rtc/compatible"
echo "7.3.7-ztos-b1lte" > "$A/proc/sys/kernel/osrelease"
printf 'MemTotal:        7716480 kB\nMemFree:  100 kB\n' > "$A/proc/meminfo"
printf 'DEVNAME=sda1\nPARTNAME=efs\n' > "$A/sys/class/block/sda1/uevent"
printf 'DEVNAME=sda31\nPARTN=31\nPARTNAME=userdata\n' > "$A/sys/class/block/sda31/uevent"
printf 'DEVNAME=sdb7\nPARTNAME=userdata_old\n' > "$A/sys/class/block/sdb7/uevent"
echo "EXEMPLE " > "$A/sys/block/sda/device/vendor"; echo "REF-0001 " > "$A/sys/block/sda/device/model"; echo 249999360 > "$A/sys/block/sda/size"
echo "PIEGE" > "$A/sys/block/sdb/device/vendor"; echo "PIEGE" > "$A/sys/block/sdb/device/model"; echo 1000 > "$A/sys/block/sdb/size"
echo 0x14e4 > "$A/sys/bus/pci/devices/0000:01:00.0/vendor"; echo 0x4475 > "$A/sys/bus/pci/devices/0000:01:00.0/device"
printf 'NAME="ztOS"\nVERSION_ID="0.5.2-alpha"\nZTOS_KERNEL="7.3.7"\n' > "$A/systeme/etc/os-release"
lire() { "$T/build/zrecovery-image" sys "$1" "$2" "$3" "$T/sys" 2> /dev/null; }
attendu() { # NOM SORTIE LIGNE... : chaque ligne doit figurer telle quelle
	local nom=$1 sortie=$2 l; shift 2
	for l in "$@"; do
		grep -qxF -- "$l" <<<"$sortie" || { bad "lecture, $nom : « $l » absent"; return; }
	done
	ok "lecture, $nom"
}
s=$(lire "$A" "$A/systeme" "$A/etat")
attendu "carte et puces depuis l'arbre matériel" "$s" "brand=Samsung" "model=Galaxy S10" "variant=SM-G973F" \
	"codename=beyond1lte" "cpu=Samsung Exynos 9820" "gpu=Arm Mali-G76 MP12" "pmic=Samsung S2MPS19" "wifi=Broadcom BCM4375"
attendu "mémoire arrondie au gigaoctet" "$s" "memory_gb=8"
attendu "stockage : le disque de la partition userdata, pas un autre" "$s" "storage=EXEMPLE REF-0001 · UFS · 119 Go"
attendu "ce qui n'est pas lisible reste vide (pas de nœud, pas de modem)" "$s" "charger=" "bt=" "modem=" "imei=" "serial="
attendu "version lue dans le système, sans l'étape" "$s" "version=0.5.2" "from_system=1" "kernel=7.3.7"
[ "$(cat "$A/etat/last-version" 2> /dev/null)" = 0.5.2 ] && ok "lecture, la version vue est notée" || bad "lecture, version non notée"
s=$(lire "$A" "" "$A/etat")
attendu "système illisible : la dernière version notée" "$s" "version=0.5.2" "from_system=0"
echo "0.5.2; rm -rf /" > "$A/etat/last-version"
s=$(lire "$A" "" "$A/etat")
attendu "une note qui n'est pas un numéro de version n'est pas crue" "$s" "version="
s=$(lire "$A/vide" "" "")
attendu "rien de lisible : rien d'inventé" "$s" "version=" "brand=" "cpu=" "memory_gb=" "storage=" "wifi="

# 6. les images de la documentation
if [ -n "$IMAGES" ] && [ "$ko" = 0 ]; then
	mkdir -p "$IMAGES"
	"$T/build/zrecovery-image" screens "$IMAGES" 780 1688 > /dev/null
	python3 -I "$R/ppm2png.py" "$IMAGES"
	ok "images : $IMAGES"
fi

if [ "$ko" = 0 ]; then echo ZRECOVERY_OK; else echo ZRECOVERY_KO; exit 1; fi
