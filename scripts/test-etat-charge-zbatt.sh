#!/bin/bash
# test-etat-charge-zbatt : l'état de charge de zbatt quand la jauge du noyau
# dit « Unknown » (correctif 0113 de ztMETRO, écart E17 de
# docs/versions/052-max77705.md), SANS root et sans téléphone.
# Écrit pour ztOS beyond1lte, 2026-12-12 (branche integration-052), avec
# Claude (Anthropic).
#
#   bash scripts/test-etat-charge-zbatt.sh
#
# 1. ztmetro/ de omonullos-beyondx b05e159 (git archive) reçoit tous nos
#    correctifs (patch -p1 --forward --fuzz=0, comme build-b1lte-image.sh).
# 2. scripts/test-etat-charge-zbatt.c est compilé par le gcc de WSL (en-tête
#    seul, sans bibliothèque : pas besoin de la racine arm64) avec le
#    core/ztos-hw.h obtenu, ZT_HW_ROOT posé sur un dossier temporaire, et
#    lancé : le vrai hw_status_or_zbatt contre un faux /run/zbatt/status.
# 3. Les quatre lecteurs de l'état (Paramètres, ZrnDevTest, Power Management,
#    la tuile du shell) passent par lui juste après la lecture de la jauge,
#    et plus aucun ne lit /run/zbatt/status seulement quand la jauge est vide.
# Durée : 2 s environ.
#
# Variable : BX (défaut ~/src/omonullos-beyondx).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
die() { echo "test-etat-charge-zbatt: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
command -v gcc > /dev/null || die "gcc absent"
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$T"
for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
	patch -d "$T/ztmetro" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
		die "${p##*/} ne s'applique pas"
done
Z=$T/ztmetro
KO=0
ok() { echo "OK  $*"; }
ko() { echo "KO  $*"; KO=$((KO + 1)); }

echo "== hw_status_or_zbatt, à l'exécution"
mkdir -p "$T/hw/run/zbatt"
gcc -std=gnu11 -Wall -Wextra -Werror -O2 -I"$Z/core" -DZT_HW_ROOT="\"$T/hw\"" \
	-o "$T/essai" "$SRC/scripts/test-etat-charge-zbatt.c" || die "compilation"
if "$T/essai"; then ok "hw_status_or_zbatt : tous les cas"; else ko "hw_status_or_zbatt"; fi

echo "== les quatre lecteurs"
# fonction (ou passage) de chaque lecteur : la lecture de la jauge, puis la règle
lecteur() {	# QUOI FICHIER DEBUT FIN LECTURE
	local f
	f=$(sed -n "/$3/,/$4/p" "$Z/$2")
	[ -n "$f" ] || { ko "$1 : passage introuvable"; return; }
	# (dans les cinq lignes qui suivent : un commentaire peut les séparer)
	if grep -A5 -F "$5" <<<"$f" | grep -v '^[[:space:]]*/\?\*' | grep -q 'hw_status_or_zbatt('; then
		ok "$1 : la jauge lue, puis hw_status_or_zbatt"
	else
		ko "$1 : pas de hw_status_or_zbatt après la lecture de la jauge"
	fi
}
lecteur "Paramètres (battery_status)" settings/ztsettings.c '^static void battery_status(' '^}' \
	'read_sys_file(hw_file(hw_battery(), "status"), out, size);'
lecteur "ZrnDevTest (capteurs)" devtest/zrndevtest.c '^static double draw_sensors(' '^}' \
	'zmc_read_file(hw_file(hw_battery(), "status"), a, sizeof(a));'
lecteur "Power Management (load_battery_data)" power/ztpower.c '^static void load_battery_data(' '^}' \
	'read_sysfs_str(BATTERY_PATH "/status", pdata.status, sizeof(pdata.status), "");'
lecteur "tuile de Power Management (power_sample)" ztmetro.c '^static void power_sample(' '^}' \
	'status[strcspn(status, "\n")] = 0;'
for f in power/ztpower.c ztmetro.c; do
	grep -qE '^#include "(core/)?ztos-hw\.h"' "$Z/$f" && ok "$f inclut ztos-hw.h" || ko "$f n'inclut pas ztos-hw.h"
done
# l'ancienne règle (zbatt seulement si la jauge est vide) n'existe plus
if grep -nE 'if \(!(out|pdata\.status|status|a)\[0\]\)[^;]*zbatt/status|ZBATT_PATH "/status"' \
		"$Z/settings/ztsettings.c" "$Z/power/ztpower.c" "$Z/ztmetro.c" "$Z/devtest/zrndevtest.c" | grep -v '^\S*:[0-9]*: *[/*]'; then
	ko "une lecture de /run/zbatt/status gardée seulement quand la jauge est vide"
else
	ok "plus de lecture de /run/zbatt/status réservée à une jauge vide"
fi
# hors ztos-hw.h, la branche « pas de jauge » de ZrnDevTest lit zbatt elle-même (0004) : gardée
grep -qF 'zmc_read_file(ZT_HW_ROOT "/run/zbatt/status", a, sizeof(a));	/* 0004 */' "$Z/devtest/zrndevtest.c" &&
	ok "ZrnDevTest sans jauge : l'état de zbatt comme avant (0004)" || ko "ZrnDevTest sans jauge : branche de 0004 changée"

echo "== $KO KO"
[ "$KO" = 0 ] && echo ETAT_CHARGE_ZBATT_OK
exit $(( KO > 0 ))
