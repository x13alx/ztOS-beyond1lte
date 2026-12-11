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
#     du système, dernière version notée, et rien d'inventé quand rien n'est lisible ;
#   - journaux du dernier démarrage : lus dans la mémoire persistante du noyau,
#     identifiants masqués, lignes inquiétantes signalées ; actions tracées, jamais
#     exécutées sur le PC.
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

# 6. journaux et actions (numéro de série et IMEI inventés pour l'essai)
mkdir -p "$A/sys/fs/pstore"
printf '[    0.000000] Linux version 7.3.7\n[    1.2] androidboot.serialno=0000000000 ok\n[    2.0] modem: imei 356938035643809 read\n[    3.1] ufshcd: link startup failed\n' > "$A/sys/fs/pstore/console-ramoops-0"
printf 'Kernel panic - not syncing: essai\n' > "$A/sys/fs/pstore/dmesg-ramoops-0"
echo "0.5.2" > "$A/etat/last-version"
: > "$A/actions"
s=$(lire "$A" "$A/systeme" "$A/etat")
attendu "journal du noyau lu dans la mémoire persistante" "$s" "log_kernel=4" "log_kernel: [    0.000000] Linux version 7.3.7"
attendu "ligne inquiétante signalée" "$s" "log_kernel:![    3.1] ufshcd: link startup failed" "log_crash:!Kernel panic - not syncing: essai"
attendu "onglet sans source : vide, sans erreur" "$s" "log_system=0"
if grep -q -e "serialno=0000000000" -e 356938035643809 <<<"$s"; then
	bad "journaux : un identifiant est sorti en clair"
else
	ok "journaux : numéro de série et IMEI masqués"
fi
[ "$(tr '\n' ',' < "$A/actions")" = "restart,poweroff,download,usb-shell on,usb-shell off,copy-logs,reset," ] &&
	ok "actions tracées, pas exécutées" || bad "actions : $(tr '\n' ',' < "$A/actions" 2> /dev/null)"

# 6 bis. le programme du téléphone (zr-main.c), en mode d'essai : l'écran est un
# fichier, les entrées un fichier d'événements du noyau (touches et tactile)
if make -s -C "$R" B="$T/build" CFLAGS="-std=gnu11 -O2 -Wall -Wextra -Werror" zrecovery > "$T/make2.log" 2>&1; then
	ok "programme du téléphone compilé sans avertissement"
else
	bad "compilation du programme du téléphone : $(tail -n 5 "$T/make2.log")"
fi
E=$T/essai; mkdir -p "$E" "$T/ref"
joue() {	# joue mot... : dernière ligne de la trace, puis les actions tracées
	python3 -I "$R/mkevenements.py" "$E/evenements" 844 "$@"
	: > "$A/actions"; rm -f "$E/trace" "$E/ecran.ppm"
	ZR_ESSAI=$E "$T/build/zrecovery" --racine "$A" --systeme "$A/systeme" --etat "$A/etat" --a-blanc || echo "code $?"
	echo "$(tail -n 1 "$E/trace" 2> /dev/null) | $(tr '\n' ',' < "$A/actions")"
}
vers() { [ "$1" = "$2" ] && ok "$3" || bad "$3 : obtenu « $1 », attendu « $2 »"; }
LANGUE="vd vd vd vd vd vd vd p"		# jusqu'au bouton OK de l'écran des langues
ACCUEIL="$LANGUE t:290:800"		# puis « continuer », au doigt
"$T/build/zrecovery-image" screens "$T/ref" 780 1688 > /dev/null
joue > /dev/null
cmp -s "$E/ecran.ppm" "$T/ref/en/1-langue.ppm" && ok "première image : identique à celle de la variante image" ||
	bad "première image différente de la variante image"
vers "$(joue $LANGUE)" "ecran=1 langue=0 shell_usb=0 mot= | " "touches : volume bas et marche/arrêt mènent à l'avertissement"
vers "$(joue vd vd vd p vd vd vd vd p)" "ecran=1 langue=2 shell_usb=0 mot= | " "touches : une langue choisie, puis OK"
vers "$(joue $ACCUEIL)" "ecran=2 langue=0 shell_usb=0 mot= | " "tactile : un toucher sur « continuer » mène à l'accueil (échelle du tactile juste)"
vers "$(joue $LANGUE t:100:400)" "ecran=1 langue=0 shell_usb=0 mot= | " "tactile : un toucher hors de tout bouton ne fait rien"
vers "$(joue $ACCUEIL vd p)" "ecran=2 langue=0 shell_usb=0 mot= | restart," "accueil : redémarrer (tracé, pas exécuté)"
vers "$(joue $ACCUEIL vd vd vd p)" "ecran=2 langue=0 shell_usb=0 mot= | download," "accueil : mode téléchargement (tracé)"
vers "$(joue $ACCUEIL vd vd vd vd p)" "ecran=4 langue=0 shell_usb=0 mot= | " "accueil : journaux"
vers "$(joue $ACCUEIL vd vd vd vd p g:195:500:300 g:195:300:500)" "ecran=4 langue=0 shell_usb=0 mot= | " "journaux : glisser au doigt, on reste sur l'écran"
vers "$(joue $ACCUEIL vd vd vd vd vd p)" "ecran=3 langue=0 shell_usb=0 mot= | " "accueil : confirmation, rien n'est lancé sans le mot"
vers "$(joue $ACCUEIL vd vd vd vd vd vd vd p)" "ecran=2 langue=0 shell_usb=1 mot= | usb-shell on," "accueil : shell par USB (tracé)"
vers "$(joue $ACCUEIL vd vd vd vd vd vd vd vd p)" "ecran=5 langue=0 shell_usb=0 mot= | " "accueil : appareil"
[ -s "$E/ecran.ppm" ] && [ "$(head -c 16 "$E/ecran.ppm" | tr '\n' ' ')" = "P6 780 1688 255 " ] && ok "dernière image écrite, 780 x 1688" || bad "dernière image absente"
ZR_ESSAI=$E ZR_ESSAI_TAILLE=1440x3040 "$T/build/zrecovery" --racine "$A" --a-blanc
[ "$(head -c 16 "$E/ecran.ppm" | tr '\n' ' ')" = "P6 1440 3040 255" ] && ok "image à la taille de la dalle (1440 x 3040)" || bad "taille de dalle non prise"

# 7. les images de la documentation
if [ -n "$IMAGES" ] && [ "$ko" = 0 ]; then
	mkdir -p "$IMAGES"
	"$T/build/zrecovery-image" screens "$IMAGES" 780 1688 > /dev/null
	python3 -I "$R/ppm2png.py" "$IMAGES"
	ok "images : $IMAGES"
fi

if [ "$ko" = 0 ]; then echo ZRECOVERY_OK; else echo ZRECOVERY_KO; exit 1; fi
