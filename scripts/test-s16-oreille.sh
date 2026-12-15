#!/bin/bash
# test-s16-oreille : essai (< 30 s, dans WSL) du correctif de la détection
# d'oreille du tactile, scripts/patch-s6sy761-oreille.py (shell 16, lot 4,
# 2026-12-14). Sans téléphone, sans root.
#
# A : le correctif sur le s6sy761.c du 7.3.7 (après patch-touch-events.py) :
#     appliqué, marque présente, second passage sans effet, refus sans
#     patch-touch-events.py et sur une source changée.
# B : coupé par construction : aucune écriture I2C hors des chemins de
#     ear_detect, ear_lowpower, de l'événement d'état et de la reprise ; la
#     sonde n'écrit rien de nouveau ; valeurs écrites citées (0xEA, 0xE4,
#     0xBD, 0x62) et seulement elles.
# C : la table des valeurs brutes (s6sy761_ear_near) tirée du fichier corrigé
#     et compilée en natif : 0 loin, 1 près, 2 contact, 4 près, 5 loin.
# D : le pilote corrigé compilé seul (module hors arbre) contre l'arbre
#     out-b1, W=1 : aucun avertissement. Sauté (AV) sans cet arbre.
#
# Variables : LINUX (défaut ~/src/linux-7.3.7), KOUT (défaut
# ~/src/b1-build/linux-7.3.7/out-b1), KSRC (défaut ~/src/b1-build/linux-7.3.7).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
KSRC=${KSRC:-$HOME/src/b1-build/linux-7.3.7}
KOUT=${KOUT:-$KSRC/out-b1}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; av=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
AV() { echo "AV  $*"; av=$((av+1)); }
vrai() { local n=$1; shift; if "$@" >/dev/null 2>&1; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@" >/dev/null 2>&1; then KO "$n"; else OK "$n"; fi; }
F=drivers/input/touchscreen/s6sy761.c
neuf() {	# neuf DOSSIER : s6sy761.c du 7.3.7, avec ou sans patch-touch-events
	rm -rf "${1:?}"; mkdir -p "$1/${F%/*}"; cp "$LINUX/$F" "$1/$F"
	[ "${2:-}" = brut ] || python3 -I "$SRC/scripts/patch-touch-events.py" "$1"
}
[ -f "$LINUX/$F" ] || { echo "$LINUX/$F absent"; echo "== 0 OK, 1 KO"; exit 1; }

# A
neuf "$T/a"
vrai "A1 appliqué sur le 7.3.7" python3 -I "$SRC/scripts/patch-s6sy761-oreille.py" "$T/a"
P=$T/a/$F
egal_n() { [ "$(grep -c -- "$2" "$1")" = "$3" ]; }
vrai "A2 marque présente une fois" egal_n "$P" 'ztos beyond1lte: ear detection (patch-s6sy761-oreille.py)' 1
cp "$P" "$T/avant.c"
vrai "A3 second passage sans effet" bash -c 'python3 -I "$1" "$2" && cmp -s "$3" "$4"' _ "$SRC/scripts/patch-s6sy761-oreille.py" "$T/a" "$P" "$T/avant.c"
neuf "$T/b" brut
faux "A4 refusé sans patch-touch-events.py" python3 -I "$SRC/scripts/patch-s6sy761-oreille.py" "$T/b"
neuf "$T/c"; sed -i 's/\t\tcase S6SY761_EVENT_ID_STATUS:/\t\tcase S6SY761_EVENT_ID_STATUS: \/\* x \*\//' "$T/c/$F"
faux "A5 refusé sur une source changée" python3 -I "$SRC/scripts/patch-s6sy761-oreille.py" "$T/c"
vrai "A6 source changée laissée telle quelle" bash -c '! grep -q "ear detection" "$1"' _ "$T/c/$F"
vrai "A7 indentation du noyau (tabulations)" bash -c '! grep -nE "^ {2,}[^ *]" "$1"' _ "$P"

# B : écritures
# toutes les écritures I2C du fichier corrigé, fonction par fonction
python3 -I - "$P" > "$T/ecritures" <<'EOF'
import re, sys
s = open(sys.argv[1]).read()
# en-têtes de fonction : en colonne 0, jusqu'à « ) » puis « { » en colonne 0
heads = [(m.start(), m.group(1)) for m in
         re.finditer(r'^[a-z][\w \*]*?\b(\w+)\([^;{]*?\)\n\{', s, re.M)]
for m in re.finditer(r'i2c_smbus_write_\w+\(\s*[\w>-]+,\s*(\w+)', s):
    fn = None
    for at, name in heads:
        if at < m.start():
            fn = name
    print(fn, m.group(1))
EOF
ecr_hors() {	# écritures hors des fonctions permises
	grep -vE '^(s6sy761_input_open|s6sy761_input_close|s6sy761_power_on|s6sy761_runtime_suspend|s6sy761_runtime_resume|s6sy761_resume|s6sy761_ear_set_lp|s6sy761_ear_restore|s6sy761_ear_status|ear_detect_store|ear_lowpower_store) ' "$T/ecritures"
}
vrai "B1 aucune écriture hors des chemins prévus" bash -c '[ -z "$(cat)" ]' < <(ecr_hors)
vrai "B2 la sonde n'écrit rien de nouveau (aucune écriture dans s6sy761_probe)" bash -c '! grep -q "^s6sy761_probe " "$1"' _ "$T/ecritures"
nouveaux() { awk '$1 ~ /ear/ {print $2}' "$T/ecritures" | sort -u | paste -sd' '; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
egal "B3 registres écrits par la pièce : 0xE4, 0xBD, 0xEA, 0x62 seulement" \
	"S6SY761_APPLICATION_MODE S6SY761_CLEAR_EVENT_STACK S6SY761_PROX_POWER_OFF S6SY761_SET_EAR_DETECT" "$(nouveaux)"
vrai "B4 valeurs : 0xBD, 0xEA, 0x61, 0x6A comme Samsung" bash -c 'grep -q "S6SY761_PROX_POWER_OFF *0xbd" "$1" && grep -q "S6SY761_SET_EAR_DETECT *0xea" "$1" && grep -q "S6SY761_VENDOR_STATE *0x61" "$1" && grep -q "S6SY761_VENDOR_PROXIMITY *0x6a" "$1"' _ "$P"
vrai "B5 ear_detect : 0 ou 1 seulement" grep -qF 'if (kstrtou8(buf, 0, &val) || val > 1)' "$P"
vrai "B6 basse consommation refusée sans la détection" grep -qF 'if (val && !sdata->ear_mode)' "$P"
vrai "B7 détection coupée : basse consommation quittée d'abord" grep -qF 'if (!val && sdata->ear_lp) {' "$P"
vrai "B8 événements d'état ignorés détection coupée" bash -c 'grep -A5 "^static void s6sy761_ear_status" "$1" | grep -qF "if (!sdata->ear_mode)"' _ "$P"
vrai "B9 relances de 0xE4 bornées (5)" grep -qF 'sdata->ear_lp && sdata->ear_kicks < S6SY761_EAR_KICKS' "$P"
vrai "B10 coordonnées ignorées en basse consommation" grep -qF '(event[0] & S6SY761_MASK_TID)) || sdata->ear_lp)' "$P"

# C : table
awk '/^static bool s6sy761_ear_near\(u8 v\)$/,/^}$/' "$P" > "$T/near.c"
cat > "$T/c.c" <<'EOF'
#include <stdbool.h>
#include <stdio.h>
typedef unsigned char u8;
#include "near.c"
int main(void)
{
	static const struct { u8 v; bool near; } t[] = {
		{ 0, false }, { 1, true }, { 2, true }, { 4, true }, { 5, false },
	};
	int bad = 0;
	for (unsigned i = 0; i < sizeof(t) / sizeof(t[0]); i++)
		if (s6sy761_ear_near(t[i].v) != t[i].near) {
			printf("valeur %u : %d\n", t[i].v, s6sy761_ear_near(t[i].v));
			bad++;
		}
	return bad;
}
EOF
vrai "C1 table tirée du fichier corrigé" test -s "$T/near.c"
vrai "C2 0 loin, 1 près, 2 contact, 4 près, 5 loin" bash -c 'cd "$1" && gcc -std=c11 -Wall -Werror -o t c.c && ./t' _ "$T"

# D : compilation
if [ -f "$KOUT/.config" ] && [ -f "$KOUT/Module.symvers" ] && command -v aarch64-linux-gnu-gcc >/dev/null; then
	mkdir -p "$T/m"; cp "$P" "$T/m/s6sy761.c"; echo 'obj-m += s6sy761.o' > "$T/m/Kbuild"
	if make -s -C "$KSRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O="$KOUT" M="$T/m" W=1 \
		KCFLAGS=-Wframe-larger-than=1024 modules > "$T/cc.log" 2>&1 && [ -f "$T/m/s6sy761.ko" ] &&
		! grep -q 'warning:' "$T/cc.log"; then
		OK "D1 pilote corrigé compilé, W=1, sans avertissement ($(stat -c %s "$T/m/s6sy761.ko") octets)"
	else
		KO "D1 compilation"; sed 's/^/    /' "$T/cc.log" | head -40
	fi
else
	AV "D1 arbre $KOUT ou compilateur croisé absent : compilation non essayée"
fi
echo "== $ok OK, $ko KO, $av AV"
[ "$ko" = 0 ]
