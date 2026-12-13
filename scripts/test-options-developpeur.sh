#!/bin/bash
# test-options-developpeur : les lectures des correctifs 0077 (numéro de série
# dans « about ») et 0078 (page « mesures »), essayées par le gcc du PC, sans
# root, sans la racine arm64 ni le téléphone. Écrit pour ztOS beyond1lte,
# 2026-12-12 (branche integration-052, ligne 7 de la 0.5.2).
#
#   scripts/test-options-developpeur.sh
#
# ztmetro/ de omonullos-beyondx b05e159 reçoit nos correctifs (comme
# build-b1lte-image.sh). read_sys_file, about_serial, les définitions MEAS_*,
# la structure meas, meas_field et meas_csv_read sont extraits TELS QUELS de
# settings/ztsettings.c, compilés avec ZT_HW_ROOT vers un faux arbre, puis :
# - numéro de série : nœud de l'arbre matériel d'abord, sinon
#   androidboot.serialno= en début de mot dans la ligne de commande ; lettres
#   et chiffres seulement, 32 au plus ; rien sinon. Valeurs FAUSSES seulement
#   (règle 3 : aucun vrai numéro dans le dépôt ni dans ce test) ;
# - relevé de zmesure-b1lte : pas de fichier, fichier illisible, en-tête seul,
#   dernière ligne (heure, quatre températures), consommation de la dernière
#   heure sur batterie (fenêtre glissante, dix minutes au moins, rien sur le
#   câble), fichier de plus de 32 Kio (fin lue, première ligne coupée ôtée).
#
# Variables : BX (défaut ~/src/omonullos-beyondx).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
die() { echo "test-options-developpeur: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root (le cas « illisible » en dépend)"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = b05e159 ] || die "$BX n'est pas omonullos-beyondx b05e159"
command -v gcc > /dev/null || die "pas de gcc"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-devopts.XXXXXX")
trap 'chmod -R u+rwX "${T:?}" 2>/dev/null; rm -rf --one-file-system "${T:?}"' EXIT
mkdir "$T/zt"
git -C "$BX" archive b05e159 ztmetro | tar -x -C "$T/zt" --strip-components=1
for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
	patch -d "$T/zt" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" || die "${p##*/} ne s'applique pas"
done
Z=$T/zt/settings/ztsettings.c
grep -q '^static void about_serial(' "$Z" || die "pas d'about_serial dans ztsettings.c (0077 absent ?)"
grep -q '^static void meas_csv_read(' "$Z" || die "pas de meas_csv_read dans ztsettings.c (0078 absent ?)"
H=$T/hw
{
	cat <<C
#define _GNU_SOURCE
#include <ctype.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define ZT_HW_ROOT "$H"
C
	sed -n '/^static void read_sys_file(/,/^}/p' "$Z"
	sed -n '/^static void about_serial(/,/^}/p' "$Z"
	sed -n '/^#define MEAS_CSV\b/,/^} meas;/p' "$Z"
	sed -n '/^static bool meas_field(/,/^}/p' "$Z"
	sed -n '/^static void meas_csv_read(/,/^}/p' "$Z"
	cat <<'C'
int main(int argc, char **argv) {
	if (argc == 2 && !strcmp(argv[1], "serie")) {
		char out[64];
		about_serial(out, sizeof(out));
		printf("[%s]\n", out);
		return 0;
	}
	meas_csv_read();
	printf("etat=%d quand=[%s] t=[%s|%s|%s|%s] h=%.2f\n", meas.state, meas.when,
		meas.temp[0], meas.temp[1], meas.temp[2], meas.temp[3], meas.per_hour);
	return 0;
}
C
} > "$T/t.c"
gcc -std=gnu11 -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -o "$T/t" "$T/t.c" 2> "$T/gcc.log" ||
	{ cat "$T/gcc.log"; die "le petit programme ne compile pas"; }
[ ! -s "$T/gcc.log" ] || { cat "$T/gcc.log"; die "avertissements de gcc"; }

ok=0 ko=0
verdict() {	# verdict DESCRIPTION OBTENU ATTENDU
	if [ "$2" = "$3" ]; then echo "OK  $1"; ok=$((ok + 1)); else echo "KO  $1 : « $2 », attendu « $3 »"; ko=$((ko + 1)); fi
}

echo "== numéro de série (0077 ; valeurs fausses)"
serie() {	# serie NŒUD|- CMDLINE|- : ce que montrerait « about »
	rm -rf "$H"; mkdir -p "$H/proc/device-tree"
	[ "$1" = - ] || printf '%s\0' "$1" > "$H/proc/device-tree/serial-number"
	[ "$2" = - ] || printf '%s\n' "$2" > "$H/proc/cmdline"
	"$T/t" serie
}
verdict "nœud de l'arbre matériel" "$(serie FAUX0SERIE1 'androidboot.serialno=AUTRE9')" "[FAUX0SERIE1]"
verdict "ligne de commande, au milieu" "$(serie - 'console=tty0 androidboot.serialno=FAUX12AB loglevel=8')" "[FAUX12AB]"
verdict "ligne de commande, au début" "$(serie - 'androidboot.serialno=FAUX34CD')" "[FAUX34CD]"
verdict "ligne de commande, en dernier" "$(serie - 'quiet androidboot.serialno=FAUX56EF')" "[FAUX56EF]"
verdict "ni l'un ni l'autre (le S10 aujourd'hui)" "$(serie - 'console=tty0 fbcon=font:TER16x32 loglevel=8 panic=0')" "[]"
verdict "aucun fichier" "$(serie - -)" "[]"
verdict "pas en début de mot : ignoré" "$(serie - 'xandroidboot.serialno=FAUX78')" "[]"
verdict "autre chose que lettres et chiffres : rien" "$(serie - 'androidboot.serialno=FAUX-12 x=1')" "[]"
verdict "plus de 32 signes : rien" "$(serie - "androidboot.serialno=$(printf 'A%.0s' {1..33})")" "[]"
verdict "32 signes : montrés" "$(serie - "androidboot.serialno=$(printf 'B%.0s' {1..32})")" "[$(printf 'B%.0s' {1..32})]"

echo "== relevé de zmesure-b1lte (0078)"
CSV=$H/var/log/ztos/mesures/mesures.csv
COL="horodatage,epoch,bat_pct,bat_etat,bat_ma,bat_mv,bat_temp_c,cpu_pct,ram_mio,ram_tot_mio,swap_mio,swap_tot_mio,f_little,f_mid,f_big,t_little,t_mid,t_big,t_g3d,gpu_mode,gpu_lie,gpu_mhz,gpu_pct,ecran"
ligne() {	# ligne EPOCH POURCENT ÉTAT [TEMPÉRATURES] : une ligne comme zmesure-b1lte l'écrit
	printf '%s,%s,%s,%s,-312,3870,,12.5,2100,7400,0,4000,1950,1794,2730,%s,arret,0,,,on\n' \
		"$(date -u -d "@$1" '+%F %T')" "$1" "$2" "$3" "${4:-41.0,43.5,47.0,39.5}"
}
neuf() { rm -rf "$H"; mkdir -p "${CSV%/*}"; }
mesure() { "$T/t"; }
neuf; rm -rf "${CSV%/*}"
verdict "pas de fichier : minuteur arrêté" "$(mesure)" "etat=0 quand=[] t=[|||] h=-1.00"
neuf; echo "$COL" > "$CSV"
verdict "en-tête seul : pas encore de ligne" "$(mesure)" "etat=2 quand=[] t=[|||] h=-1.00"
neuf; { echo "$COL"; ligne 1000000 80 Discharging; } > "$CSV"; chmod 000 "$CSV"
verdict "fichier illisible" "$(mesure)" "etat=1 quand=[] t=[|||] h=-1.00"
chmod 644 "$CSV"
# une heure sur batterie, de 80 % à 76 %, une ligne par minute : 4 %/h
neuf; { echo "$COL"; for i in $(seq 0 60); do ligne $((1000000 + 60 * i)) $((80 - 4 * i / 60)) Discharging; done; } > "$CSV"
verdict "une heure sur batterie, 80 → 76 % : 4 %/h, dernière ligne lue" "$(mesure)" \
	"etat=3 quand=[$(date -u -d @1003600 '+%F %T')] t=[41.0|43.5|47.0|39.5] h=4.00"
# deux heures, 90 → 82 % : la dernière heure seule (86 → 82)
neuf; { echo "$COL"; for i in $(seq 0 120); do ligne $((2000000 + 60 * i)) $((90 - 8 * i / 120)) Discharging; done; } > "$CSV"
verdict "deux heures, 90 → 82 % : la dernière heure seule, 4 %/h" "$(mesure | sed 's/.* h=/h=/')" "h=4.00"
# une heure sur batterie, puis la dernière ligne sur le câble : inconnu
neuf; { echo "$COL"; for i in $(seq 0 60); do ligne $((3000000 + 60 * i)) 70 Discharging; done; ligne 3003660 70 Charging; } > "$CSV"
verdict "dernière ligne sur le câble : consommation inconnue" "$(mesure | sed 's/.* h=/h=/')" "h=-1.00"
# cinq minutes seulement sur batterie après le câble
neuf; { echo "$COL"; ligne 4000000 60 Charging; for i in $(seq 1 5); do ligne $((4000000 + 60 * i)) 60 Discharging; done; } > "$CSV"
verdict "cinq minutes sur batterie : trop peu" "$(mesure | sed 's/.* h=/h=/')" "h=-1.00"
# températures vides (pas de devmem) : vides
neuf; { echo "$COL"; ligne 5000000 50 Discharging ',,,'; } > "$CSV"
verdict "températures non mesurées : vides" "$(mesure | sed 's/.* t=/t=/')" "t=[|||] h=-1.00"
# plus de 32 Kio : la fin seulement, première ligne coupée ôtée
neuf; { echo "$COL"; for i in $(seq 0 400); do ligne $((6000000 + 60 * i)) $((100 - i / 10)) Discharging; done; } > "$CSV"
[ "$(stat -c %s "$CSV")" -gt 32768 ] || die "le fichier d'essai devrait dépasser 32 Kio"
verdict "fichier de plus de 32 Kio : dernière ligne, 6 %/h" "$(mesure)" \
	"etat=3 quand=[$(date -u -d @6024000 '+%F %T')] t=[41.0|43.5|47.0|39.5] h=6.00"

echo "== $ok OK, $ko KO (test-options-developpeur)"
[ "$ko" = 0 ]
