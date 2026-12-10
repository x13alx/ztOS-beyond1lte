#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06
#
# test-camera-k1.sh : essai à vide de la fonction k1_lire de
# docs/procedures/procedure-camera.md (marche K1, lectures seules), contre un faux
# devmem. Sur le PC, sans téléphone ni noyau ; quelques secondes.
#
#   bash scripts/test-camera-k1.sh
#
# Contrôle : seulement « sudo devmem ADRESSE 32 » ; aucune écriture ; les
# adresses lues sont exactement celles du tableau 2.1 (aucune dans le domaine
# ISPPRE, 0x17000000-0x172fffff) ; chacune une fois ; arrêts et portes.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PROC=$SRC/docs/procedures/procedure-camera.md
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

OK=0 KO=0
ok() { echo "  OK   $1"; OK=$((OK + 1)); }
ko() { echo "  ECHEC $1"; KO=$((KO + 1)); }
vrai() { local t=$1; shift; if "$@" >/dev/null 2>&1; then ok "$t"; else ko "$t"; fi; }
faux() { local t=$1; shift; if "$@" >/dev/null 2>&1; then ko "$t"; else ok "$t"; fi; }
egal() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1"; echo "       attendu : [$2]"; echo "       obtenu  : [$3]"; fi; }

echo "K1. fonction de lecture de la procédure caméra"
sed -n '/^<!-- k1-lecture:debut -->$/,/^<!-- k1-lecture:fin -->$/p' "$PROC" | grep -v '^<!--\|^```' > "$T/lire.sh"
vrai "bloc de lecture extrait de procedure-camera.md" grep -q '^k1_lire() {$' "$T/lire.sh"
egal "devmem : seulement « sudo devmem \"\$2\" 32 », une fois" 'sudo devmem "$2" 32' \
	"$(grep -v '^[[:space:]]*#' "$T/lire.sh" | grep -o '[a-z]* *devmem[^)]*' | paste -sd'|')"
faux "aucun gpioget, gpioset, i2cget, i2cset, i2cdetect, /sys/class/gpio, debugfs ni tee" \
	grep -qE 'gpio(get|set|mon)|i2c(get|set|detect|transfer)|/sys/class/gpio|debug|tee' "$T/lire.sh"

# adresses du tableau 2.1 de la procédure (sources citées là-bas)
cat > "$T/attendu.txt" <<'EOF'
0x15862500
0x15862504
0x1a241014
0x1a241810
0x1a24202c
0x1a24300c
0x1a243008
0x1a241094
0x1a241884
0x1a2420a0
0x10402018
0x10802030
0x10800160
0x10801808
0x10802010
0x10802044
0x10802048
0x1080301c
0x10800260
0x10801828
0x10802078
0x108020e0
0x108020e4
0x108020e8
0x108020ec
0x1080305c
0x10803060
0x10802094
0x10821038
EOF
sort -u "$T/attendu.txt" > "$T/attendu.tri"
egal "29 adresses attendues, toutes différentes" 29 "$(wc -l < "$T/attendu.tri")"
# chaque adresse du code figure dans le tableau 2.1 du document
for a in $(cat "$T/attendu.txt"); do
	grep -q "\`$a\`" "$PROC" || ko "adresse $a absente du tableau 2.1"
done
ok "adresses du test toutes citées dans le document"

# lance NOM [ADRESSE=VALEUR...] : k1_lire contre un faux devmem
lance() {
	local _K_SEANCE_=$T/k-$1; shift
	(
		declare -A REG=()
		for x; do REG[$((${x%%=*}))]=$((${x#*=})); done
		sudo() { "$@"; }
		devmem() {
			if [ $# -ne 2 ] || [ "$2" != 32 ]; then echo "$*" >> "$_K_SEANCE_.ecr"; return 1; fi
			printf '%#x\n' $(($1)) >> "$_K_SEANCE_.lus"
			printf '0x%08X\n' "${REG[$(($1))]:-0}"
		}
		: > "$_K_SEANCE_.lus"; : > "$_K_SEANCE_.ecr"
		# shellcheck source=/dev/null
		. "$T/lire.sh"
		if k1_lire > "$_K_SEANCE_.out" 2>&1; then echo "code 0"; else echo "code $?"; fi >> "$_K_SEANCE_.out"
	)
}
lance zero
egal "tout à 0 : aucune écriture" 0 "$(wc -l < "$T/k-zero.ecr")"
egal "tout à 0 : code 0, sans ARRET" "code 0|0" "$(tail -1 "$T/k-zero.out")|$(grep -c ARRET "$T/k-zero.out" || true)"
vrai "tout à 0 : ISPPRE ETEINT affiché" grep -qx 'ISPPRE ETEINT' "$T/k-zero.out"
if diff "$T/attendu.tri" <(sort -u "$T/k-zero.lus") > "$T/diff.txt"; then ok "adresses lues = tableau 2.1"
else ko "adresses lues différentes du tableau 2.1"; head -20 "$T/diff.txt"; fi
egal "chaque adresse lue une seule fois" "" "$(sort "$T/k-zero.lus" | uniq -d)"
egal "rien dans le domaine ISPPRE (0x170…-0x172…) ni dans les blocs I2C" "" \
	"$(grep -E '^0x17[0-2]|^0x1088|^0x1092' "$T/k-zero.lus" || true)"
egal "domaine lu en premier" "0x15862500 0x15862504" "$(head -2 "$T/k-zero.lus" | paste -sd' ')"
lance allume 0x15862504=0x1
vrai "état bit 0 = 1 : ISPPRE ALLUME" grep -qx 'ISPPRE ALLUME' "$T/k-allume.out"
lance sysreg 0x10802094=0x00100000
vrai "porte SYSREG_PERIC1 fermée : SW_CONF non lu, code 0" \
	test "$(grep -c '^0x10821038$' "$T/k-sysreg.lus")" = 0 -a "$(tail -1 "$T/k-sysreg.out")" = "code 0"
lance gpio1 0x10802030=0x00100000
vrai "porte GPIO_PERIC1 fermée : signalée, lecture continue" \
	test "$(grep -c FERMEE "$T/k-gpio1.out")" = 1 -a "$(tail -1 "$T/k-gpio1.out")" = "code 0"
# devmem qui échoue : ARRET, code 1, plus rien n'est lu
(
	sudo() { "$@"; }
	# r appelle devmem dans $(…) : le compte se fait par le fichier
	devmem() { echo "$1" >> "$T/k-echec.lus"; [ "$(wc -l < "$T/k-echec.lus")" -lt 3 ] || return 1; echo 0x0; }
	: > "$T/k-echec.lus"
	. "$T/lire.sh"
	if k1_lire > "$T/k-echec.out" 2>&1; then echo "code 0"; else echo "code $?"; fi >> "$T/k-echec.out"
)
vrai "lecture refusée : ARRET puis code 1" test "$(grep -c '^ARRET lecture' "$T/k-echec.out")" = 1 -a "$(tail -1 "$T/k-echec.out")" = "code 1"
egal "lecture refusée : rien n'est lu après" 3 "$(wc -l < "$T/k-echec.lus")"
egal "toutes les séances : aucune écriture" 0 "$(cat "$T"/k-*.ecr | wc -l)"

echo
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
