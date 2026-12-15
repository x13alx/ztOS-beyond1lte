#!/bin/bash
# test-s16-relance : essai (< 1 min, dans WSL) de scripts/patch-s6sy761-relance.py
# (shell 16, lot 5, 2026-12-14) : le tactile relancé quand la puce redémarre
# d'elle-même. Sans téléphone, sans root.
#
# A : appliqué sur le s6sy761.c du 7.3.7 après patch-touch-events.py ;
#     second passage sans effet ; refus sans patch-touch-events.py et sur une
#     source changée ; avec patch-s6sy761-oreille.py, dans les deux ordres.
# B : écritures (règle 11) : la pièce n'ajoute que 0x30 (fonctions tactiles,
#     S6SY761_MASK_TOUCH) et 0x10 (SENSE_ON), dans s6sy761_restarted seulement,
#     les deux déjà écrites par le pilote d'origine ; SENSE_ON seulement
#     périphérique ouvert ; déclenchées par INFO / BOOT_COMPLETE / 0x20 et
#     par rien d'autre ; appelée après le traitement de l'événement.
# C : le pilote corrigé compilé seul contre out-b1, W=1, sans avertissement :
#     relance seule, puis relance et oreille. Sauté (AV) sans l'arbre.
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
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
F=drivers/input/touchscreen/s6sy761.c
R=$SRC/scripts/patch-s6sy761-relance.py
O=$SRC/scripts/patch-s6sy761-oreille.py
neuf() {	# neuf DOSSIER [brut] : s6sy761.c du 7.3.7 (+ patch-touch-events)
	rm -rf "${1:?}"; mkdir -p "$1/${F%/*}"; cp "$LINUX/$F" "$1/$F"
	[ "${2:-}" = brut ] || python3 -I "$SRC/scripts/patch-touch-events.py" "$1"
}
[ -f "$LINUX/$F" ] || { echo "$LINUX/$F absent"; echo "== 0 OK, 1 KO"; exit 1; }

# A
neuf "$T/a"
vrai "A1 appliqué sur le 7.3.7" python3 -I "$R" "$T/a"
P=$T/a/$F
egal "A2 marque une fois" 1 "$(grep -c 'ztos beyond1lte: IC restart (patch-s6sy761-relance.py)' "$P")"
cp "$P" "$T/avant.c"
vrai "A3 second passage sans effet" bash -c 'python3 -I "$1" "$2" && cmp -s "$3" "$4"' _ "$R" "$T/a" "$P" "$T/avant.c"
neuf "$T/b" brut
faux "A4 refusé sans patch-touch-events.py" python3 -I "$R" "$T/b"
neuf "$T/c"; sed -i 's/^\t\tdefault:$/\t\tdefault: \/\* x \*\//' "$T/c/$F"
faux "A5 refusé sur une source changée" python3 -I "$R" "$T/c"
vrai "A6 indentation du noyau" bash -c '! grep -nE "^ {2,}[^ *]" "$1"' _ "$P"
neuf "$T/ro"; vrai "A7 relance puis oreille" bash -c 'python3 -I "$1" "$3" && python3 -I "$2" "$3"' _ "$R" "$O" "$T/ro"
neuf "$T/or"; vrai "A8 oreille puis relance" bash -c 'python3 -I "$2" "$3" && python3 -I "$1" "$3"' _ "$R" "$O" "$T/or"
vrai "A9 les deux marques, une fois chacune, dans les deux ordres" bash -c \
	'for f; do [ "$(grep -c "IC restart (patch-s6sy761-relance.py)" "$f")" = 1 ] && [ "$(grep -c "ear detection (patch-s6sy761-oreille.py)" "$f")" = 1 ] || exit 1; done' _ "$T/ro/$F" "$T/or/$F"

# B : écritures, fonction par fonction (même lecture que test-s16-oreille.sh)
ecritures() {
	python3 -I - "$1" <<'EOF'
import re, sys
s = open(sys.argv[1]).read()
heads = [(m.start(), m.group(1)) for m in
         re.finditer(r'^[a-z][\w \*]*?\b(\w+)\([^;{]*?\)\n\{', s, re.M)]
for m in re.finditer(r'i2c_smbus_write_\w+\(\s*[\w>-]+,\s*(\w+)', s):
    fn = None
    for at, name in heads:
        if at < m.start():
            fn = name
    print(fn, m.group(1))
EOF
}
ecritures "$LINUX/$F" | sort > "$T/e0"
ecritures "$P" | sort > "$T/e1"
egal "B1 écritures ajoutées : 0x30 et SENSE_ON, dans s6sy761_restarted seulement" \
	"s6sy761_restarted S6SY761_SENSE_ON|s6sy761_restarted S6SY761_TOUCH_FUNCTION" \
	"$(comm -13 "$T/e0" "$T/e1" | paste -sd'|')"
egal "B2 aucune écriture d'origine retirée" "" "$(comm -23 "$T/e0" "$T/e1")"
vrai "B3 valeur de 0x30 : S6SY761_MASK_TOUCH, comme s6sy761_power_on" \
	grep -qF 'i2c_smbus_write_word_data(c, S6SY761_TOUCH_FUNCTION, S6SY761_MASK_TOUCH);' "$P"
vrai "B4 SENSE_ON seulement périphérique ouvert" bash -c \
	'grep -A1 "if (input_device_enabled(sdata->input))" "$1" | grep -qF "i2c_smbus_write_byte(c, S6SY761_SENSE_ON);"' _ "$P"
vrai "B5 déclencheur : INFO, BOOT_COMPLETE, 0x20 et rien d'autre" bash -c \
	'grep -A8 "^static void s6sy761_restarted" "$1" | grep -q "S6SY761_EVENT_INFO" &&
	 grep -qF "event[1] != S6SY761_INFO_BOOT_COMPLETE || event[2] != S6SY761_INFO_RESTARTED)" "$1" &&
	 grep -q "^#define S6SY761_INFO_RESTARTED\s*0x20" "$1"' _ "$P"
vrai "B6 appelé après le traitement de l'événement (après le switch)" bash -c \
	'grep -B3 "s6sy761_restarted(sdata, event);" "$1" | grep -qx "		}"' _ "$P"
vrai "B7 doigts relâchés avant toute écriture" bash -c \
	'awk "/^static void s6sy761_restarted/,/^}/" "$1" | grep -n "input_mt_report_slot_inactive\|i2c_smbus_write" | head -1 | grep -q slot_inactive' _ "$P"
vrai "B8 sonde inchangée" bash -c 'diff <(awk "/^static int s6sy761_probe/,/^}/" "$1") <(awk "/^static int s6sy761_probe/,/^}/" "$2")' _ "$LINUX/$F" "$P"

# C : compilation
compile() {	# compile FICHIER NOM
	rm -rf "$T/m"; mkdir -p "$T/m"; cp "$1" "$T/m/s6sy761.c"; echo 'obj-m += s6sy761.o' > "$T/m/Kbuild"
	if make -s -C "$KSRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O="$KOUT" M="$T/m" W=1 \
		KCFLAGS=-Wframe-larger-than=1024 modules > "$T/cc.log" 2>&1 && [ -f "$T/m/s6sy761.ko" ] &&
		! grep -q 'warning:' "$T/cc.log"; then
		OK "$2 compilé, W=1, sans avertissement ($(stat -c %s "$T/m/s6sy761.ko") octets)"
	else
		KO "$2 : compilation"; sed 's/^/    /' "$T/cc.log" | head -30
	fi
}
if [ -f "$KOUT/.config" ] && [ -f "$KOUT/Module.symvers" ] && command -v aarch64-linux-gnu-gcc >/dev/null; then
	compile "$P" "C1 relance seule"
	compile "$T/ro/$F" "C2 relance et oreille"
else
	AV "C arbre $KOUT ou compilateur croisé absent : compilation non essayée"
fi
echo "== $ok OK, $ko KO, $av AV"
[ "$ko" = 0 ]
