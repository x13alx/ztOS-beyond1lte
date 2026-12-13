#!/bin/bash
# test-console-serie-b1lte : la console série éteinte par défaut (0.5.2,
# décision de x13alx du 2026-12-12), essayée sans root, sans la racine arm64 ni
# le téléphone. Écrit pour ztOS beyond1lte, 2026-12-12 (branche
# integration-052).
#
#   scripts/test-console-serie-b1lte.sh
#
# 1. ztos-console-serie (le vrai script de la surcouche) dans un faux
#    système : faux systemctl et faux pkill dans le PATH, qui notent leurs
#    arguments et si le témoin existe au moment de l'appel ; ZCONSOLE_DIR,
#    ZCONSOLE_SYS, ZCONSOLE_KMSG vers un dossier d'essai. Usage, « on »,
#    « off », ordre (témoin avant la connexion), refus (pas de port, dossier
#    absent, témoin lien ou dossier), échecs de systemctl et de pkill.
# 2. Le témoin est le même partout : celui du script, celui de la surcharge
#    de serial-getty@ttyGS0 (ConditionPathExists=), celui que nomme 0114.
# 3. Le correctif ztMETRO 0114 : ztmetro/ de omonullos-beyondx b05e159 reçoit
#    nos correctifs (comme build-b1lte-image.sh) ; app_script et tout le
#    bloc de la console série (de SERIAL_UNIT à serial_tick) sont extraits
#    TELS QUELS de settings/ztsettings.c, compilés par le gcc du PC avec de
#    faux zmc_watch_fd, zmc_busy, zmc_every et une boucle qui appelle le
#    surveillant comme celle de ztMETRO ; un faux systemctl dans le PATH.
#    L'interrupteur montre ce que dit systemd, jamais ce qui a été demandé.
#
# Variables : BX (défaut ~/src/omonullos-beyondx).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
DS=$SRC/devices/samsung-beyond1lte
PATCHES=$DS/patches/ztmetro
SCRIPT=$DS/overlay/usr/local/sbin/ztos-console-serie
DROPIN=$DS/overlay/usr/lib/systemd/system/serial-getty@ttyGS0.service.d/ztos-temoin.conf
die() { echo "test-console-serie: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ -f "$SCRIPT" ] && [ -f "$DROPIN" ] || die "script ou surcharge absent de la surcouche"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = b05e159 ] || die "$BX n'est pas omonullos-beyondx b05e159"
command -v gcc > /dev/null || die "pas de gcc"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-console.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT

ok=0 ko=0
verdict() {	# verdict DESCRIPTION OBTENU ATTENDU
	if [ "$2" = "$3" ]; then echo "OK  $1"; ok=$((ok + 1)); else echo "KO  $1 : « $2 », attendu « $3 »"; ko=$((ko + 1)); fi
}

# --- faux outils : notent leurs arguments ; codes de sortie réglables ---
F=$T/faux
mkdir -p "$F"
cat > "$F/systemctl" <<'S'
#!/bin/bash
# faux systemctl de l'essai : « is-active » lit $FX/etat ; « start » et
# « stop » notent l'appel et si le témoin existe à ce moment
case $1 in
is-active)
	echo "is-active $2" >> "$FX/journal"
	e=$(cat "$FX/etat" 2>/dev/null || echo inactive); echo "$e"
	[ "$e" = active ] ;;
start|stop)
	t=non; [ -e "$FX/var-lib-ztos/console-serie.on" ] && t=oui
	echo "$1 $2 temoin=$t" >> "$FX/journal"
	[ ! -e "$FX/refus-$1" ] || exit 1
	case $2 in
	ztos-console-serie@on.service) [ -e "$FX/sans-effet" ] || echo active > "$FX/etat" ;;
	ztos-console-serie@off.service) [ -e "$FX/sans-effet" ] || echo inactive > "$FX/etat" ;;
	esac
	exit 0 ;;
*) echo "faux systemctl : $*" >> "$FX/journal"; exit 9 ;;
esac
S
cat > "$F/pkill" <<'S'
#!/bin/bash
echo "pkill $*" >> "$FX/journal"
exit "$(cat "$FX/pkill-code" 2>/dev/null || echo 0)"
S
chmod 755 "$F/systemctl" "$F/pkill"
export FX=$T/fx

# --- 1. ztos-console-serie ---
neuf() {	# un faux système : port présent, dossier du témoin présent
	rm -rf "$FX"
	mkdir -p "$FX/sys/class/tty/ttyGS0" "$FX/var-lib-ztos"
	: > "$FX/kmsg"
}
cs() {	# cs ARG… : code de sortie, puis le journal des faux outils sur une ligne
	local rc=0
	PATH="$F:$PATH" ZCONSOLE_DIR="$FX/var-lib-ztos" ZCONSOLE_SYS="$FX/sys" ZCONSOLE_KMSG="$FX/kmsg" \
		bash "$SCRIPT" "$@" > "$FX/sortie" 2>&1 || rc=$?
	printf '%s|%s' "$rc" "$(tr '\n' ';' 2>/dev/null < "$FX/journal")"
}
temoin() { if [ -L "$FX/var-lib-ztos/console-serie.on" ]; then echo lien; elif [ -f "$FX/var-lib-ztos/console-serie.on" ]; then echo fichier; elif [ -e "$FX/var-lib-ztos/console-serie.on" ]; then echo autre; else echo absent; fi; }

echo "== 1. ztos-console-serie"
neuf; verdict "sans argument : usage, code 2, rien" "$(cs)" "2|"
neuf; verdict "mot inconnu : code 2, rien" "$(cs allume)" "2|"
neuf; verdict "deux mots : code 2, rien" "$(cs on off)" "2|"
neuf; verdict "on : témoin posé avant le démarrage de la connexion" "$(cs on)" "0|start serial-getty@ttyGS0.service temoin=oui;"
verdict "on : le témoin est un fichier ordinaire" "$(temoin)" fichier
verdict "on : vide, et lisible par tous (0644 sous le masque 022 de systemd)" \
	"$(umask 022; rm -f "$FX/var-lib-ztos/console-serie.on"; rm -f "$FX/journal"; cs on >/dev/null; stat -c '%s %a' "$FX/var-lib-ztos/console-serie.on")" "0 644"
verdict "on : une ligne au journal du noyau" "$(grep -c '^zboot| ztos-console-serie: console serie allumee' "$FX/kmsg")" 1
rm -f "$FX/journal"
verdict "on une seconde fois : le témoin reste, la connexion est redemandée" "$(cs on)|$(temoin)" "0|start serial-getty@ttyGS0.service temoin=oui;|fichier"
neuf; rm -r "$FX/sys/class/tty/ttyGS0"
verdict "on sans ttyGS0 (gadget absent) : rien n'est fait" "$(cs on)|$(temoin)" "1||absent"
neuf; rm -r "$FX/var-lib-ztos"
verdict "on sans le dossier du témoin : rien n'est fait" "$(cs on)" "1|"
neuf; rm -r "$FX/var-lib-ztos"; mkdir -p "$FX/ailleurs"; ln -s "$FX/ailleurs" "$FX/var-lib-ztos"
verdict "on, dossier du témoin en lien : rien n'est fait" "$(cs on)|$(ls -A "$FX/ailleurs" | wc -l)" "1||0"
neuf; ln -s "$FX/cible" "$FX/var-lib-ztos/console-serie.on"
verdict "on, témoin en lien : rien n'est fait, la cible n'est pas créée" "$(cs on)|$([ -e "$FX/cible" ] && echo creee || echo non)" "1||non"
neuf; mkdir "$FX/var-lib-ztos/console-serie.on"
verdict "on, témoin en dossier : rien n'est fait" "$(cs on)" "1|"
neuf; : > "$FX/refus-start"
verdict "on, démarrage refusé : code 1, témoin posé (la connexion démarrera au prochain démarrage)" "$(cs on)|$(temoin)" \
	"1|start serial-getty@ttyGS0.service temoin=oui;|fichier"
neuf; : > "$FX/var-lib-ztos/console-serie.on"
verdict "off : témoin retiré avant l'arrêt, puis raccrochage de ttyGS0" "$(cs off)|$(temoin)" \
	"0|stop serial-getty@ttyGS0.service temoin=non;pkill -HUP -t ttyGS0;|absent"
verdict "off : une ligne au journal du noyau" "$(grep -c '^zboot| ztos-console-serie: console serie eteinte' "$FX/kmsg")" 1
neuf
verdict "off, déjà éteinte : sans erreur" "$(cs off)" "0|stop serial-getty@ttyGS0.service temoin=non;pkill -HUP -t ttyGS0;"
neuf; echo 1 > "$FX/pkill-code"
verdict "off, aucune session ouverte (pkill 1) : sans erreur" "$(cs off | cut -d'|' -f1)" 0
neuf; echo 2 > "$FX/pkill-code"
verdict "off, pkill en échec (2) : code 1" "$(cs off | cut -d'|' -f1)" 1
neuf; : > "$FX/var-lib-ztos/console-serie.on"; : > "$FX/refus-stop"
verdict "off, arrêt refusé : code 1, témoin retiré quand même, pas de raccrochage" "$(cs off)|$(temoin)" \
	"1|stop serial-getty@ttyGS0.service temoin=non;|absent"
neuf; : > "$FX/cible"; ln -s "$FX/cible" "$FX/var-lib-ztos/console-serie.on"
verdict "off, témoin en lien : le lien est retiré, sa cible gardée" "$(cs off | cut -d'|' -f1)|$(temoin)|$([ -e "$FX/cible" ] && echo gardee)" "0|absent|gardee"

echo "== 2. un seul témoin"
t_script=$(sed -n 's/^DIR=\${ZCONSOLE_DIR:-\(.*\)}$/\1/p' "$SCRIPT")/$(sed -n 's/^TEMOIN=\$DIR\///p' "$SCRIPT")
t_dropin=$(sed -n 's/^ConditionPathExists=//p' "$DROPIN")
verdict "script et surcharge de serial-getty@ttyGS0 : le même témoin, dans /var (les données)" "$t_script|$t_dropin" \
	"/var/lib/ztos/console-serie.on|/var/lib/ztos/console-serie.on"
verdict "l'unité donne ce dossier au script (StateDirectory=ztos)" \
	"$(grep -cx 'StateDirectory=ztos' "$DS/overlay/etc/systemd/system/ztos-console-serie@.service")" 1

echo "== 3. correctif 0114 (ztsettings)"
mkdir "$T/zt"
git -C "$BX" archive b05e159 ztmetro | tar -x -C "$T/zt" --strip-components=1
for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
	patch -d "$T/zt" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" || die "${p##*/} ne s'applique pas"
done
Z=$T/zt/settings/ztsettings.c
grep -q '^#define SERIAL_UNIT' "$Z" || die "pas de SERIAL_UNIT dans ztsettings.c (0114 absent ?)"
sed -n '/^#define SERIAL_UNIT/,/^static double draw_devopts(/p' "$Z" | sed '$d' > "$T/bloc.c"
verdict "0114 : aucun sudo, aucune écriture de fichier, aucun system() dans le bloc" \
	"$(grep -v '^ \*\|^/\*' "$T/bloc.c" | grep -cE '\bsudo\b|fopen|\bopen\(|unlink|rename|system\(|console-serie\.on' || true)" 0
verdict "0114 : les deux seules unités démarrées sont @on et @off" \
	"$(grep -o '"ztos-console-serie@[a-z]*\.service"' "$T/bloc.c" | sort -u | tr '\n' ' ')" \
	'"ztos-console-serie@off.service" "ztos-console-serie@on.service" '
verdict "0114 : l'état est lu de serial-getty@ttyGS0 par systemctl is-active" \
	"$(grep -c '"systemctl", "is-active", SERIAL_UNIT' "$T/bloc.c")|$(grep -cx '#define SERIAL_UNIT	"serial-getty@ttyGS0.service"' "$T/bloc.c")" "1|1"
{
	cat <<'C'
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
enum { PAGE_OTHER, PAGE_DEVOPTS };
static struct { int page; } zmc = { PAGE_DEVOPTS };
static int w_fd = -1;
static void (*w_cb)(int, void *);
static void zmc_watch_fd(int fd, void (*cb)(int, void *), void *data) {
	(void)data;
	if (cb) { w_fd = fd; w_cb = cb; }
	else if (fd == w_fd) { w_fd = -1; w_cb = NULL; }
}
static bool busy;
static void zmc_busy(bool b) { busy = b; }
static void zmc_redraw(void) {}
static int every = -1;
static void zmc_every(int ms, void (*tick)(void)) { (void)tick; every = ms; }
C
	sed -n '/^static int app_script(/,/^}/p' "$Z"
	cat "$T/bloc.c"
	cat <<'C'
/* the main loop: the watcher called while its fd is readable */
static void boucle(void) {
	while (w_fd >= 0) {
		fd_set s;
		FD_ZERO(&s);
		FD_SET(w_fd, &s);
		if (select(w_fd + 1, &s, NULL, NULL, NULL) > 0) w_cb(w_fd, NULL);
	}
}
int main(int argc, char **argv) {
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "lire")) serial_read();
		else if (!strcmp(argv[i], "basculer")) serial_toggle();
		else if (!strcmp(argv[i], "tic")) serial_tick();
		else if (!strcmp(argv[i], "ailleurs")) zmc.page = PAGE_OTHER;
		else if (!strncmp(argv[i], "mot:", 4)) { printf("%d\n", serial_parse_active(argv[i] + 4)); return 0; }
		boucle();
	}
	printf("etat=%d echec=%d occupe=%d tache=%d minuteur=%d\n", serial.state, serial.failed, busy, serial.job, every);
	return 0;
}
C
} > "$T/t.c"
gcc -std=gnu11 -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -o "$T/t" "$T/t.c" 2> "$T/gcc.log" ||
	{ cat "$T/gcc.log"; die "le petit programme ne compile pas"; }
[ ! -s "$T/gcc.log" ] || { cat "$T/gcc.log"; die "avertissements de gcc"; }
iu() {	# iu ÉTAT_DE_SYSTEMD ÉTAPE… : ce que montre l'interrupteur, puis les appels de systemctl
	rm -rf "$FX"; mkdir -p "$FX"
	echo "$1" > "$FX/etat"; shift
	local s
	s=$(PATH="$F:$PATH" "$T/t" "$@")
	printf '%s|%s' "$s" "$(tr '\n' ';' 2>/dev/null < "$FX/journal")"
}
for m in active:1 activating:1 reloading:1 inactive:0 failed:0 deactivating:0 unknown:0 "":0 actif:0 activex:0; do
	verdict "is-active « ${m%:*} » : $([ "${m##*:}" = 1 ] && echo allumée || echo éteinte)" "$("$T/t" "mot:${m%:*}")" "${m##*:}"
done
verdict "page ouverte : l'état est lu (éteinte)" "$(iu inactive lire)" \
	"etat=0 echec=0 occupe=0 tache=0 minuteur=-1|is-active serial-getty@ttyGS0.service;"
verdict "page ouverte : l'état est lu (allumée)" "$(iu active lire)" \
	"etat=1 echec=0 occupe=0 tache=0 minuteur=-1|is-active serial-getty@ttyGS0.service;"
verdict "appui avant la première lecture : rien" "$(iu inactive basculer)" "etat=-1 echec=0 occupe=0 tache=0 minuteur=-1|"
verdict "éteinte, un appui : @on démarré, puis l'état relu : allumée" "$(iu inactive lire basculer)" \
	"etat=1 echec=0 occupe=0 tache=0 minuteur=-1|is-active serial-getty@ttyGS0.service;start ztos-console-serie@on.service temoin=non;is-active serial-getty@ttyGS0.service;"
verdict "allumée, un appui : @off démarré, puis l'état relu : éteinte" "$(iu active lire basculer)" \
	"etat=0 echec=0 occupe=0 tache=0 minuteur=-1|is-active serial-getty@ttyGS0.service;start ztos-console-serie@off.service temoin=non;is-active serial-getty@ttyGS0.service;"
verdict "deux appuis : allumée puis éteinte" "$(iu inactive lire basculer basculer | cut -d'|' -f1)" \
	"etat=0 echec=0 occupe=0 tache=0 minuteur=-1"
rm -rf "$FX"; mkdir -p "$FX"; echo inactive > "$FX/etat"; : > "$FX/refus-start"
verdict "démarrage refusé (polkit, unité en échec) : « pas modifiée », état relu : éteinte" \
	"$(PATH="$F:$PATH" "$T/t" lire basculer)" "etat=0 echec=1 occupe=0 tache=0 minuteur=-1"
rm -rf "$FX"; mkdir -p "$FX"; echo inactive > "$FX/etat"; : > "$FX/sans-effet"
verdict "démarrage accepté mais connexion toujours arrêtée : l'interrupteur montre éteinte" \
	"$(PATH="$F:$PATH" "$T/t" lire basculer)" "etat=0 echec=0 occupe=0 tache=0 minuteur=-1"
verdict "minuteur, page ouverte : l'état est relu" "$(iu active tic)" \
	"etat=1 echec=0 occupe=0 tache=0 minuteur=-1|is-active serial-getty@ttyGS0.service;"
verdict "minuteur, page quittée (plus loin) : il s'arrête, rien n'est lu" "$(iu active ailleurs tic)" \
	"etat=-1 echec=0 occupe=0 tache=0 minuteur=0|"

echo "== $ok OK, $ko KO (test-console-serie-b1lte)"
[ "$ko" = 0 ]
