#!/bin/bash
# test-zrecovery-b1lte : zrecovery, le programme d'écran de la recovery de ztOS,
# en variante « image », sur le PC (gcc du PC, pas de téléphone, pas de qemu).
# Écrit pour ztOS beyond1lte, 2026-12-11 (docs/recovery/plan-de-construction.md,
# marches 1 et 2).
#
#   scripts/test-zrecovery-b1lte.sh                 les contrôles (quelques secondes)
#   scripts/test-zrecovery-b1lte.sh --images DIR    en plus, les 36 écrans en PNG dans DIR
#                                                   (780 x 1688, ceux de la documentation),
#                                                   et les 66 de la recovery 1.2 dans DIR/1.2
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
#     exécutées sur le PC ;
#   - recovery 1.2 : état des données (interrupteur « garder mes données »),
#     journal du travail, vrai crochet reinstall lancé par zr-sys.c (choix
#     transmis, effacement seulement annoncé, annulation pendant l'attente).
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
if python3 -I "$R/mktextes.py" "$R/textes.json" "$T/s.c" "$R/zr-ui.c" "$R/zr-image.c" "$R/zr-sys.c" > "$T/textes.log" 2>&1; then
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
	if python3 -I "$R/mktextes.py" "$T/faute.json" "$T/f.c" "$R/zr-ui.c" "$R/zr-image.c" "$R/zr-sys.c" > "$T/faute.log" 2>&1; then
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
if "$T/build/zrecovery-image" work "$T/tel12" 1440 3040 > "$T/tel12.log" 2>&1 &&
   [ "$(find "$T/tel12" -name '*.ppm' -size +12000k | wc -l)" = 96 ]; then
	ok "recovery 1.2 : 96 écrans nouveaux (16 par langue, dont 5 de la console série) dessinés en 1440 x 3040"
else
	bad "écrans 1.2 en 1440 x 3040 : $(tail -n 2 "$T/tel12.log")"
fi

# 5. lecture du système, contre un arbre d'exemple : l'arbre matériel est celui du
# profil recoveryram (#92, dtc du DTB construit : soc@0, UFS désactivé, bus
# 15d60000 du MAX77705 sans enfant, aucun nœud du S2MPS19) ; disques, PCI et
# système : valeurs inventées pour l'essai
A=$T/arbre
DT=$A/proc/device-tree
mkdir -p "$DT/soc@0/ufs@13d60000" "$DT/soc@0/gpu@18500000" "$DT/soc@0/i2c@15d60000" \
	"$DT/soc@0/system-controller@15860000/reboot-mode" \
	"$A/proc/sys/kernel" "$A/sys/class/block/sda31" "$A/sys/class/block/sda1" "$A/sys/class/block/sdb7" \
	"$A/sys/block/sda/device" "$A/sys/block/sdb/device" "$A/sys/bus/pci/devices/0000:01:00.0" "$A/systeme/etc" "$A/etat" "$A/vide"
printf 'Samsung Galaxy S10 (SM-G973F)\0' > "$DT/model"
printf 'samsung,beyond1lte\0samsung,exynos9820\0' > "$DT/compatible"
printf 'simple-bus\0' > "$DT/soc@0/compatible"
printf 'samsung,exynos9820-ufs\0' > "$DT/soc@0/ufs@13d60000/compatible"
printf 'disabled\0' > "$DT/soc@0/ufs@13d60000/status"
printf 'samsung,exynos9820-mali\0arm,mali-bifrost\0' > "$DT/soc@0/gpu@18500000/compatible"
printf 'samsung,exynos9820-hsi2c\0samsung,exynosautov9-hsi2c\0' > "$DT/soc@0/i2c@15d60000/compatible"
printf 'okay\0' > "$DT/soc@0/i2c@15d60000/status"
printf 'samsung,exynos9820-pmu\0syscon\0simple-mfd\0' > "$DT/soc@0/system-controller@15860000/compatible"
printf 'syscon-reboot-mode\0' > "$DT/soc@0/system-controller@15860000/reboot-mode/compatible"
echo "7.3.7-ztos-b1lte" > "$A/proc/sys/kernel/osrelease"
printf 'MemTotal:        7716480 kB\nMemFree:  100 kB\n' > "$A/proc/meminfo"
printf 'DEVNAME=sda1\nPARTNAME=efs\n' > "$A/sys/class/block/sda1/uevent"
printf 'DEVNAME=sda31\nPARTN=31\nPARTNAME=userdata\n' > "$A/sys/class/block/sda31/uevent"
printf 'DEVNAME=sdb7\nPARTNAME=userdata_old\n' > "$A/sys/class/block/sdb7/uevent"
echo "EXEMPLE " > "$A/sys/block/sda/device/vendor"; echo "REF-0001 " > "$A/sys/block/sda/device/model"; echo 249999360 > "$A/sys/block/sda/size"
echo "PIEGE" > "$A/sys/block/sdb/device/vendor"; echo "PIEGE" > "$A/sys/block/sdb/device/model"; echo 1000 > "$A/sys/block/sdb/size"
echo 0x14e4 > "$A/sys/bus/pci/devices/0000:01:00.0/vendor"; echo 0x4475 > "$A/sys/bus/pci/devices/0000:01:00.0/device"
printf 'NAME="ztOS"\nVERSION_ID="0.5.2-alpha"\nZTOS_KERNEL="7.3.7"\n' > "$A/systeme/etc/os-release"
echo "78 -310" > "$A/batterie"	# la jauge, dans les essais (zr-sys.c, battery_read)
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
	"codename=beyond1lte" "cpu=Samsung Exynos 9820" "gpu=Arm Mali-G76 MP12" "pmic=Samsung S2MPS19" \
	"charger=Maxim MAX77705" "wifi=Broadcom BCM4375"
attendu "mémoire arrondie au gigaoctet" "$s" "memory_gb=8"
attendu "stockage : le disque de la partition userdata, pas un autre" "$s" "storage=EXEMPLE REF-0001 · UFS · 119 Go"
# section 15, point 4 (2026-12-12) : numéro de série et IMEI « non disponible »
# (jamais un chiffre inventé) ; Bluetooth = la puce du Wi-Fi lue sur le PCIe ;
# modem = intégré au processeur, s'il est reconnu
attendu "Appareil : série et IMEI non disponibles, Bluetooth par la puce du Wi-Fi, modem intégré" "$s" \
	"bt=Broadcom BCM4375" "modem=intégré au processeur" "imei=non disponible" "serial=non disponible"
W2=$T/arbre-sans-wifi; mkdir -p "$W2"; cp -r "$A/proc" "$W2/"
attendu "sans Wi-Fi lu, pas de Bluetooth nommé (l'arbre seul ne suffit pas)" "$(lire "$W2" "" "")" "wifi=" "bt=" "modem=intégré au processeur"
attendu "batterie : niveau lu" "$s" "batterie=78 % -310 mA"
BA=$T/arbre-batterie; mkdir -p "$BA"; cp -r "$A/proc" "$BA/"
attendu "batterie : jauge illisible, rien n'est inventé" "$(lire "$BA" "" "")" "batterie=non lue 0 % 0 mA"
echo "64 1200" > "$BA/batterie"; attendu "batterie : en charge" "$(lire "$BA" "" "")" "batterie=64 % 1200 mA"
echo "140 0" > "$BA/batterie"; attendu "batterie : valeur hors de 0 à 100 refusée" "$(lire "$BA" "" "")" "batterie=non lue 140 % 0 mA"
# la jauge n'est que lue : une seule adresse (0x36), deux registres (0x06, 0x0b), aucun message d'écriture de donnée
awk '/^static int gauge16/,/^}/' "$R/zr-sys.c" > "$T/jauge.c"
if [ "$(grep -o 'gauge16(fd, 0x' "$R/zr-sys.c" | wc -l)" = 2 ] && grep -q 'gauge16(fd, 0x06, &soc) && !gauge16(fd, 0x0b, &cur)' "$R/zr-sys.c" &&
	grep -q '{ .addr = 0x36, .flags = 0, .len = 1, .buf = &reg },' "$T/jauge.c" && [ "$(grep -c 'I2C_RDWR' "$R/zr-sys.c")" = 1 ] &&
	! grep -q 'I2C_SMBUS\|i2c_smbus' "$R"/zr-*.c; then
	ok "jauge : lecture seule (adresse 0x36, registres 0x06 et 0x0b, un octet envoyé : le numéro du registre)"
else
	bad "jauge : le code fait autre chose que lire 0x06 et 0x0b à l'adresse 0x36"
fi
# version de la recovery : définie une seule fois, affichée par l'écran « Appareil »
if [ "$(grep -c '#define ZR_RECOVERY_VERSION "1.3"' "$R/zr.h")" = 1 ] && [ "$(cat "$R"/zr-*.c "$R/zr.h" | grep -c '"1\.3"')" = 1 ] &&
	grep -qF 'snprintf(v[i], sizeof(v[i]), "%s %s", ZR_RECOVERY_NAME, ZR_RECOVERY_VERSION);' "$R/zr-ui.c"; then
	ok "version de la recovery : 1.3, définie une seule fois (zr.h), affichée en dernière ligne de « Appareil »"
else
	bad "version de la recovery : définition ou affichage absent"
fi
# le bus du MAX77705 désactivé : pas de chargeur ; une autre carte : ni l'un ni l'autre
B=$T/arbre-bus-coupe; mkdir -p "$B/proc"; cp -r "$DT" "$B/proc/"
printf 'disabled\0' > "$B/proc/device-tree/soc@0/i2c@15d60000/status"
attendu "bus du chargeur désactivé : chargeur non lu" "$(lire "$B" "" "")" "pmic=Samsung S2MPS19" "charger="
C=$T/arbre-autre-carte; mkdir -p "$C/proc"; cp -r "$DT" "$C/proc/"
printf 'samsung,beyond2lte\0samsung,exynos9820\0' > "$C/proc/device-tree/compatible"
attendu "autre carte : alimentation et charge non lues" "$(lire "$C" "" "")" "pmic=" "charger=" "cpu=Samsung Exynos 9820"
# l'arbre du profil root : le S2MPS19 nommé par le nœud de son horloge
RT=$T/arbre-root; mkdir -p "$RT/proc"; cp -r "$DT" "$RT/proc/"
printf 'samsung,beyond2lte\0samsung,exynos9820\0' > "$RT/proc/device-tree/compatible"
mkdir -p "$RT/proc/device-tree/soc@0/rtc@203c000"
printf 'ztos,beyond1lte-s2mps19-rtc\0' > "$RT/proc/device-tree/soc@0/rtc@203c000/compatible"
attendu "nœud du S2MPS19 (root) : nommé par son compatible, quelle que soit la carte" "$(lire "$RT" "" "")" "pmic=Samsung S2MPS19" "charger="
attendu "version lue dans le système, sans l'étape" "$s" "version=0.5.2" "from_system=1" "kernel=7.3.7"
[ "$(cat "$A/etat/last-version" 2> /dev/null)" = 0.5.2 ] && ok "lecture, la version vue est notée" || bad "lecture, version non notée"
s=$(lire "$A" "" "$A/etat")
attendu "système illisible : la dernière version notée" "$s" "version=0.5.2" "from_system=0"
echo "0.5.2; rm -rf /" > "$A/etat/last-version"
s=$(lire "$A" "" "$A/etat")
attendu "une note qui n'est pas un numéro de version n'est pas crue" "$s" "version="
s=$(lire "$A/vide" "" "")
attendu "rien de lisible : rien d'inventé" "$s" "version=" "brand=" "cpu=" "memory_gb=" "storage=" "wifi=" "bt=" "modem="
attendu "autre carte, même processeur : modem intégré" "$(lire "$C" "" "")" "modem=intégré au processeur"
printf 'samsung,beyond1lte\0samsung,exynos9825\0' > "$C/proc/device-tree/compatible"
attendu "processeur non reconnu : pas de modem nommé" "$(lire "$C" "" "")" "cpu=" "modem="

# 5 bis. recovery 1.3 : le modem, jamais démarré. Fausse partition radio : la
# TOC et le bloc de version de la copie du 2026-11-21 (positions, adresses,
# tailles, et les champs de 16 octets à 0x17aa00), le reste à zéro ; efs,
# sec_efs et cpefs aux tailles de zmodem-b1lte.sh, sans contenu.
M=$T/arbre-modem; mkdir -p "$M/sys/class/block" "$M/dev" "$M/systeme/usr/local/sbin"; cp -r "$A/proc" "$M/"
part() {	# DOSSIER NOM PARTNAME SECTEURS
	mkdir -p "$1/sys/class/block/$2"
	printf 'MAJOR=8\nDEVNAME=%s\nDEVTYPE=partition\nPARTNAME=%s\n' "$2" "$3" > "$1/sys/class/block/$2/uevent"
	echo "$4" > "$1/sys/class/block/$2/size"
}
fausse_radio() {	# FICHIER [sans-bloc|sans-nv] : la tête de radio, et 4 Mio de MAIN
	python3 -I - "$@" <<'PY'
import struct, sys
f, mode = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else '')
toc = [(b'TOC', 0, 0x40008000, 0x410, 0, 5), (b'BOOT', 0x420, 0x40000000, 0x1ff0, 0xaa9b4405, 1),
       (b'MAIN', 0x2420, 0x40010000, 0x262d250, 0x68ee790, 2), (b'VSS', 0x262f680, 0x47800000, 0x5dfbc0, 0x40e003fb, 3),
       (b'NV', 0, 0x45600000, 0x100000, 0, 4), (b'OFFSET', 0x7aa00, 0, 0x85600, 0, 5)]
d = bytearray(0x2420 + (4 << 20))
for k, (n, *v) in enumerate(e for e in toc if not (mode == 'sans-nv' and e[0] == b'NV')):
    d[32 * k:32 * k + 32] = n.ljust(12, b'\0') + struct.pack('<5I', *v)
if mode != 'sans-bloc':
    champs = [b'REV0.3', b'G973FXXSGHWC2', b'G973F.001', b'SM-G973F']
    bloc = b''.join(c.ljust(16, b'\0') for c in champs) + b'S5000AP_S_20200113_055234\0\0\0S5000AP_BEYOND1\0'
    d[0x17aa00:0x17aa00 + len(bloc)] = bloc
    d[0x17aa10 - 0x100:0x17aa10 - 0x100 + 13] = b'G973FPIEGE001'	# une chaine seule, hors d'un bloc : ignoree
open(f, 'wb').write(d)
PY
}
part "$M" sda16 radio 102400; part "$M" sda3 efs 40960; part "$M" sda7 sec_efs 40960; part "$M" sdd1 cpefs 12288
part "$M" sda31 userdata 232669184
fausse_radio "$M/dev/sda16"; : > "$M/dev/sda3"; : > "$M/dev/sda7"; : > "$M/dev/sdd1"
printf '#!/bin/sh\nSYS_REV=0xaa\n# SYS_REV=0xbb (commentaire)\n' > "$M/systeme/usr/local/sbin/zmodemd-b1lte"
s=$(lire "$M" "$M/systeme" "")
attendu "modem : S5000AP et sa version lus dans radio (TOC, bloc de version), révision de ztOS, partitions" "$s" \
	"modem=Samsung S5000AP · LTE" "modem_fw=G973FXXSGHWC2" "board_rev=0xaa (valeur de ztOS)" \
	"modem_parts=radio 50 · efs 20 · sec_efs 20 · cpefs 6" "imei=non disponible"
! grep -q 'G973FPIEGE' <<<"$s" && ok "modem : une chaîne hors du bloc de version n'est pas prise" || bad "modem : chaîne hors bloc prise"
attendu "modem : sans système installé, révision non lue (rien d'inventé)" "$(lire "$M" "" "")" "board_rev=" "modem_fw=G973FXXSGHWC2"
printf 'SYS_REV=0xaa; reboot\nSYS_REV=0xa\n' > "$M/systeme/usr/local/sbin/zmodemd-b1lte"
attendu "modem : SYS_REV mal formé refusé" "$(lire "$M" "$M/systeme" "")" "board_rev="
fausse_radio "$M/dev/sda16" sans-bloc
attendu "modem : pas de bloc de version : ni version ni nom inventés" "$(lire "$M" "" "")" "modem_fw=" "modem=intégré au processeur"
fausse_radio "$M/dev/sda16" sans-nv
attendu "modem : TOC sans NV : refusée comme par zmodemd" "$(lire "$M" "" "")" "modem_fw=" "modem=intégré au processeur"
fausse_radio "$M/dev/sda16"; echo 102399 > "$M/sys/class/block/sda16/size"
attendu "modem : radio d'une autre taille : rien lu dedans (règle 12)" "$(lire "$M" "" "")" "modem_fw=" \
	"modem_parts=radio taille inattendue · efs 20 · sec_efs 20 · cpefs 6"
echo 102400 > "$M/sys/class/block/sda16/size"; part "$M" sdb9 radio 102400; rm -rf "${M:?}/sys/class/block/sdd1"
attendu "modem : deux radio, pas de cpefs : rien lu, dit tel quel" "$(lire "$M" "" "")" "modem_fw=" \
	"modem_parts=radio en double · efs 20 · sec_efs 20 · cpefs absente"
grep -q 'O_RDONLY | O_CLOEXEC' <(awk '/^static void modem_read/,/^}/' "$R/zr-sys.c") &&
	! awk '/^static void modem_read/,/^}/' "$R/zr-sys.c" | grep -qE 'O_RDWR|O_WRONLY|pwrite|write\(' &&
	ok "modem : radio ouverte en lecture seule, aucune écriture dans modem_read" || bad "modem : modem_read ouvre ou écrit autrement qu'en lecture"
# la copie de NV : « zdata nv-etat » (zdata factice), son code dit en mots
NVT=$T/nv; mkdir -p "$NVT/bin"; cp -r "$A/proc" "$NVT/"
for e in "0:faite" "5:pas encore faite" "7:présente mais pas conforme : à examiner" "3:aucune donnée de ztOS" \
	"6:ztOS n'a pas encore démarré sur ces données" "1:illisible"; do
	printf '#!/bin/sh\n[ "$*" = nv-etat ] || exit 9\nexit %s\n' "${e%%:*}" > "$NVT/bin/zdata"; chmod +x "$NVT/bin/zdata"
	attendu "copie du NV : code ${e%%:*}" "$(lire "$NVT" "" "")" "nv=${e#*:}"
done
attendu "copie du NV : pas de zdata, illisible" "$(lire "$A/vide" "" "")" "nv=illisible"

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
[ "$(tr '\n' ',' < "$A/actions")" = "restart,poweroff,download,usb-shell on,usb-shell off,reset," ] &&
	ok "actions tracées, pas exécutées" || bad "actions : $(tr '\n' ',' < "$A/actions" 2> /dev/null)"
vers() { [ "$1" = "$2" ] && ok "$3" || bad "$3 : obtenu « $1 », attendu « $2 »"; }

# 6 quater. recovery 1.2 : l'état des données (zdata etat, lu par l'écran pour
# offrir « garder mes données »), le journal du travail, et le vrai crochet
# reinstall lancé par zr-sys.c (zflash et zdata factices) : le choix transmis,
# l'annulation pendant l'attente du PC, rien d'effacé sans l'avoir annoncé
D=$T/donnees; mkdir -p "$D/bin" "$D/run"
donnees() {	# CODE : un zdata factice qui rend CODE à « zdata etat »
	printf '#!/bin/sh\n[ "$*" = etat ] || exit 9\necho "ZDATA essai"\nexit %s\n' "$1" > "$D/bin/zdata"; chmod +x "$D/bin/zdata"
	"$T/build/zrecovery-image" sys "$D" "" "" "$T/sys" 2> /dev/null | grep '^donnees='
}
vers "$(donnees 0)" "donnees=1" "données : ZR_DATA valide, l'interrupteur est offert"
vers "$(donnees 3)" "donnees=0" "données : absentes, pas d'interrupteur (elles seront créées)"
vers "$(donnees 5)" "donnees=-1" "données : état illisible, pas d'interrupteur, rien d'effacé"
rm -f "$D/bin/zdata"
vers "$("$T/build/zrecovery-image" sys "$D" "" "" "$T/sys" 2> /dev/null | grep '^donnees=')" "donnees=-1" "données : pas de zdata, illisible"
# le journal du travail : la fin du fichier (128 Kio), la première ligne coupée
# écartée, les identifiants masqués
{ head -c 140000 /dev/zero | tr '\0' 'x'; printf '\nzflash: pret : en attente du PC\nzflash: serialno=0000000000 vu\nzflash: HASH 0 -> HASH 0 diff\n'; } > "$D/run/zrecovery-travail.log"
s=$("$T/build/zrecovery-image" sys "$D" "" "" "$T/sys" 2> /dev/null)
attendu "journal du travail : les dernières lignes" "$s" "travail=3" "travail: zflash: pret : en attente du PC" "travail: zflash: HASH 0 -> HASH 0 diff"
grep -q "0000000000" <<<"$s" && bad "journal du travail : un identifiant est sorti en clair" || ok "journal du travail : identifiants masqués"
grep -q "^travail: xxx" <<<"$s" && bad "journal du travail : la ligne coupée est montrée" || ok "journal du travail : la ligne coupée n'est pas montrée"
: > "$D/run/zrecovery-travail.log"
vers "$("$T/build/zrecovery-image" sys "$D" "" "" "$T/sys" 2> /dev/null | grep '^travail=')" "travail=0" "journal du travail : vide, sans erreur"

J=$T/crochet; mkdir -p "$J/bin" "$J/run" "$J/etc/zrecovery"
cp "$SRC/kernel/beyond1lte/zrecovery-reinstall.sh" "$J/etc/zrecovery/reinstall"; chmod +x "$J/etc/zrecovery/reinstall"
# zflash factice : attend le PC (5 s au plus) ; « annuler » posé par l'écran : code 3
cat > "$J/bin/zflash" <<'ZF'
#!/bin/sh
echo "zflash $*" >> "$ZR_RUN/appels"
echo "zflash: pret : en attente du PC"
i=0
while [ $i -lt 50 ]; do
	[ -e "$ZR_RUN/zrecovery.annuler" ] && { rm -f "$ZR_RUN/zrecovery.annuler"; echo "zflash: ANNULE"; exit 3; }
	[ -e "$ZR_RUN/pc" ] && { echo verification > "$ZR_RUN/zrecovery.etape"; echo "zflash: END"; exit 0; }
	sleep 0.1; i=$((i + 1))
done
exit 1
ZF
cat > "$J/bin/zdata" <<'ZD'
#!/bin/sh
echo "zdata $*" >> "$ZR_RUN/appels"
[ "$1" != etat ] || exit "$(cat "$ZR_RUN/etat-donnees")"
exit 0
ZD
chmod +x "$J/bin/zflash" "$J/bin/zdata"
crochet() {	# QUOI ETAT-DONNEES PC|annuler : les appels faits, puis l'état vu par l'écran
	rm -f "$J/run/"*; echo "$2" > "$J/run/etat-donnees"
	[ "$3" = pc ] && : > "$J/run/pc"
	ZR_BIN=$J/bin ZR_RUN=$J/run "$T/build/zrecovery-image" job "$J" "$1" $([ "$3" = annuler ] && echo annuler) > "$T/job.log" 2>&1
	echo "$(tr '\n' ',' < "$J/run/appels") $(grep '^etat=' "$T/job.log")"
}
vers "$(crochet reinstall 0 pc)" "zflash ecrire-system,zdata etat, etat=termine" "crochet : interrupteur allumé, données gardées (rien d'autre)"
vers "$(crochet reinstall-fresh 0 pc)" "zflash ecrire-system,zdata etat,zdata effacer-userdata, etat=termine" \
	"crochet : interrupteur éteint, données effacées puis recréées, APRÈS le système"
vers "$(crochet reinstall 3 pc)" "zflash ecrire-system,zdata etat,zdata creer-userdata, etat=termine" "crochet : pas de données, créées"
vers "$(crochet reinstall-fresh 3 pc)" "zflash ecrire-system,zdata etat,zdata creer-userdata, etat=termine" "crochet : éteint sans données : créées, rien à effacer"
vers "$(crochet reinstall-fresh 5 pc)" "zflash ecrire-system,zdata etat, etat=echec" "crochet : état illisible, rien d'effacé, échec visible"
vers "$(crochet reinstall-fresh 0 annuler)" "zflash ecrire-system, etat=annule" "crochet : annulé pendant l'attente du PC, ni données ni suite"
grep -q "^etape=attente" "$T/job.log" && grep -q "^annule" "$T/job.log" && grep -q "^travail: reinstall : annule depuis l'ecran" "$T/job.log" &&
	ok "crochet : l'annulation est demandée à l'étape « attente », et notée dans le journal du travail" ||
	bad "crochet : annulation : $(tr '\n' '|' < "$T/job.log")"
[ ! -e "$J/run/zrecovery.annuler" ] && ok "crochet : la demande d'annulation est retirée" || bad "crochet : demande d'annulation restée"

# 6 quinquies. recovery 1.2 : la console série de ztOS. zr-sys.c lit l'état par
# « zdata console-etat » et lance le VRAI crochet console (zdata factice, qui
# garde l'état dans un fichier) ; l'écran montre l'état relu, jamais le demandé
K=$T/console; mkdir -p "$K/bin" "$K/run" "$K/etc/zrecovery"
cp "$SRC/kernel/beyond1lte/zrecovery-console.sh" "$K/etc/zrecovery/console"; chmod +x "$K/etc/zrecovery/console"
cat > "$K/bin/zdata" <<'ZD'
#!/bin/sh
# l'état : 0 allumée, 5 éteinte, 3 pas de données, 6 jamais démarrées ; refus : le changement échoue
R=$(dirname "$0")/../run
echo "zdata $*" >> "$R/appels"
case "$1" in
console-etat) exit "$(cat "$R/etat")" ;;
console-on|console-off)
	sleep 0.3
	[ ! -e "$R/refus" ] || { echo "zdata: REFUS : essai"; exit 1; }
	case "$(cat "$R/etat")" in 0|5) ;; *) exit "$(cat "$R/etat")" ;; esac
	if [ "$1" = console-on ]; then echo 0 > "$R/etat"; else echo 5 > "$R/etat"; fi
	echo "zdata: $1 fait"; exit 0 ;;
esac
exit 9
ZD
chmod +x "$K/bin/zdata"
console() {	# QUOI ETAT [refus] : les appels, puis ce que l'écran a vu
	rm -f "$K/run/"*; echo "$2" > "$K/run/etat"; [ "${3:-}" != refus ] || : > "$K/run/refus"
	ZR_BIN=$K/bin ZR_RUN=$K/run "$T/build/zrecovery-image" job "$K" "$1" > "$T/console.log" 2>&1
	echo "$(tr '\n' ',' < "$K/run/appels") $(grep -E '^(console_avant|occupe|console|refus)=' "$T/console.log" | tr '\n' ' ')"
}
vers "$(console console-on 5)" "zdata console-etat,zdata console-on,zdata console-etat, console_avant=0 occupe=1 console=1 refus=0 " \
	"console : éteinte, allumée par le crochet, « modification » pendant, état RELU ensuite"
vers "$(console console-off 0)" "zdata console-etat,zdata console-off,zdata console-etat, console_avant=1 occupe=1 console=0 refus=0 " \
	"console : allumée, éteinte, état relu"
vers "$(console console-on 5 refus)" "zdata console-etat,zdata console-on,zdata console-etat, console_avant=0 occupe=1 console=0 refus=1 " \
	"console : changement refusé : l'état relu reste « éteinte », le refus est montré"
vers "$(console console-on 6)" "zdata console-etat,zdata console-on,zdata console-etat, console_avant=3 occupe=1 console=3 refus=1 " \
	"console : données jamais démarrées (l'écran n'offre rien ; si l'action venait quand même, zdata la refuse)"
grep -q "^== console on " "$K/run/zrecovery-travail.log" && grep -q "^== console on : code 6 " "$K/run/zrecovery-travail.log" &&
	ok "console : le crochet écrit le début, la sortie de zdata et le code dans le journal du travail" || bad "console : journal du travail"
vers "$(echo 3 > "$K/run/etat"; "$T/build/zrecovery-image" sys "$K" "" "" "$T/sys" 2> /dev/null | grep '^console=')" "console=2" "console : pas de données, rien à régler"
vers "$(echo 1 > "$K/run/etat"; "$T/build/zrecovery-image" sys "$K" "" "" "$T/sys" 2> /dev/null | grep '^console=')" "console=-1" "console : illisible, rien à régler"
vers "$("$T/build/zrecovery-image" sys "$T/vide-console" "" "" "$T/sys" 2> /dev/null | grep '^console=')" "console=-1" "console : pas de zdata, illisible"
for a in "" marche "on off" ON; do
	rm -f "$K/run/"*
	c=0; ZR_BIN=$K/bin ZR_RUN=$K/run sh "$K/etc/zrecovery/console" $a 2> /dev/null || c=$?
	[ "$c" = 2 ] && [ -z "$(ls -A "$K/run")" ] && ok "console « $a » : code 2, rien appelé, rien écrit" || bad "console « $a » : code $c"
done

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
# --usb-ouvert (2026-12-14) : le shell a été ouvert avant l'écran (demande de
# ztOS) ; l'interrupteur part allumé, sans action ; le toucher le ferme
joue_usb() {
	python3 -I "$R/mkevenements.py" "$E/evenements" 844 "$@"
	: > "$A/actions"; rm -f "$E/trace" "$E/ecran.ppm"
	ZR_ESSAI=$E "$T/build/zrecovery" --racine "$A" --systeme "$A/systeme" --etat "$A/etat" --a-blanc --usb-ouvert || echo "code $?"
	echo "$(tail -n 1 "$E/trace" 2> /dev/null) | $(tr '\n' ',' < "$A/actions")"
}
vers "$(joue_usb $ACCUEIL)" "ecran=2 langue=0 shell_usb=1 mot= | " "--usb-ouvert : l'interrupteur part allumé, aucune action"
vers "$(joue_usb $ACCUEIL vd vd vd vd vd vd vd p)" "ecran=2 langue=0 shell_usb=0 mot= | usb-shell off," "--usb-ouvert : un toucher ferme le shell (tracé)"
# suite 5 (2026-12-14) : l'interrupteur montre ce que dit le crochet, jamais la demande
vers "$(ZR_ESSAI_USB=absent joue $ACCUEIL vd vd vd vd vd vd vd p)" "ecran=2 langue=0 shell_usb=0 mot= | usb-shell on," "crochet absent : l'interrupteur reste éteint (« indisponible »)"
vers "$(ZR_ESSAI_USB=refus joue $ACCUEIL vd vd vd vd vd vd vd p)" "ecran=2 langue=0 shell_usb=0 mot= | usb-shell on," "crochet en échec : l'interrupteur reste éteint (« pas modifié »)"
# suite 5 : une installation lancée depuis le PC (crochet vivant, verrou, mode) : l'écran
# passe au suivi, quel que soit l'écran, et n'offre rien d'autre
mkdir -p "$A/run/zrecovery.encours"; echo "4242 garder-donnees" > "$A/run/zrecovery.mode"; echo "ecriture 3 11" > "$A/run/zrecovery.etape"
vers "$(joue a:0)" "ecran=6 langue=0 shell_usb=0 mot= | " "installation depuis le PC : l'écran des langues passe au suivi"
r=$(joue vd vd vd vd p vu vu p vd p)
case $r in "ecran=6 "*"| "|"ecran=7 "*"| ") ok "installation depuis le PC : aux touches, seulement le suivi et son journal, aucune action" ;;
*) bad "installation depuis le PC, touches : $r" ;; esac
r=$(joue t:100:400 t:290:800 t:390:1600 t:100:1600 t:700:1600)
case $r in *"| ") ok "installation depuis le PC : aucun toucher ne lance d'action" ;; *) bad "installation depuis le PC : action lancée : $r" ;; esac
rm -rf "${A:?}/run/zrecovery.encours" "$A/run/zrecovery.mode" "$A/run/zrecovery.etape"
vers "$(joue $LANGUE)" "ecran=1 langue=0 shell_usb=0 mot= | " "sans verrou du PC : l'écran ordinaire"
# repos : une minute sans personne, l'écran passe au noir ; la première touche ou
# le premier toucher ne fait que le rallumer
vers "$(joue $ACCUEIL a:30000 a:0)" "ecran=2 langue=0 shell_usb=0 mot= | " "repos : pas avant une minute"
vers "$(joue $ACCUEIL a:61000 a:0)" "ecran=2 langue=0 shell_usb=0 mot= repos | " "repos : écran au noir après une minute sans personne"
[ "$(tail -c +17 "$E/ecran.ppm" | tr -d '\000' | wc -c)" = 0 ] && ok "repos : l'image est entièrement noire" || bad "repos : l'image n'est pas noire"
vers "$(joue $ACCUEIL a:61000 a:0 vd)" "ecran=2 langue=0 shell_usb=0 mot= | " "repos : une touche rallume l'écran"
vers "$(joue $ACCUEIL a:61000 a:0 p)" "ecran=2 langue=0 shell_usb=0 mot= | " "repos : la touche qui rallume ne valide rien (aucune action tracée)"
vers "$(joue $ACCUEIL a:61000 a:0 t:100:200)" "ecran=2 langue=0 shell_usb=0 mot= | " "repos : le toucher qui rallume ne lance pas « redémarrer »"
vers "$(joue $ACCUEIL a:61000 a:0 t:100:200 t:100:200)" "ecran=2 langue=0 shell_usb=0 mot= | restart," "repos : le toucher suivant agit normalement"
[ -s "$E/ecran.ppm" ] && [ "$(head -c 16 "$E/ecran.ppm" | tr '\n' ' ')" = "P6 780 1688 255 " ] && ok "dernière image écrite, 780 x 1688" || bad "dernière image absente"
ZR_ESSAI=$E ZR_ESSAI_TAILLE=1440x3040 "$T/build/zrecovery" --racine "$A" --a-blanc
[ "$(head -c 16 "$E/ecran.ppm" | tr '\n' ' ')" = "P6 1440 3040 255" ] && ok "image à la taille de la dalle (1440 x 3040)" || bad "taille de dalle non prise"

# 6 ter. mode sans stockage (image d'essai du téléphone) : redémarrages réels,
# remise à zéro et réinstallation en échec visible, jamais « terminé ». Contrôle
# du code seulement : lancer un vrai redémarrage ici arrêterait la machine.
awk '/^static void sys_action/,/^}/' "$R/zr-sys.c" > "$T/action.c"
if grep -q 'if (s->no_storage) {' "$T/action.c" && grep -A3 'if (s->no_storage) {' "$T/action.c" | grep -q 'ZR_JOB_FAILED' &&
	! grep -B2 -A12 'if (s->dry) {' "$T/action.c" | grep -q 'no_storage' &&
	grep -q '"--sans-stockage"' "$R/zr-main.c" && grep -q 'sys.no_storage = no_storage;' "$R/zr-main.c"; then
	ok "sans stockage : remise à zéro et réinstallation en échec, redémarrages non simulés"
else
	bad "sans stockage : le code ne met pas la remise à zéro et la réinstallation en échec"
fi

# 7. les images de la documentation
if [ -n "$IMAGES" ] && [ "$ko" = 0 ]; then
	mkdir -p "$IMAGES"
	"$T/build/zrecovery-image" screens "$IMAGES" 780 1688 > /dev/null
	python3 -I "$R/ppm2png.py" "$IMAGES"
	ok "images : $IMAGES"
	mkdir -p "$IMAGES/1.2"
	"$T/build/zrecovery-image" work "$IMAGES/1.2" 780 1688 > /dev/null
	python3 -I "$R/ppm2png.py" "$IMAGES/1.2"
	ok "images de la recovery 1.2 : $IMAGES/1.2"
fi

if [ "$ko" = 0 ]; then echo ZRECOVERY_OK; else echo ZRECOVERY_KO; exit 1; fi
