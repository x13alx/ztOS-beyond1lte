#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# test-appel-imei : *#06# et l'état du modem dans Téléphone (correctif
# ztMETRO 0121), sans téléphone, sans racine arm64. Écrit pour ztOS
# beyond1lte, 2026-12-13 (branche 053-appel, demande de x13alx du 2026-12-13 :
# *#06# disait « modem éteint, IMEI indisponible », modem inscrit sur Free).
#
#   scripts/test-appel-imei.sh          (dans WSL)
#
# 1. ztmetro/ de omonullos-beyondx b05e159 (git archive), deux fois : avec
#    0001 à 0121, et avec 0001 à 0120 (contre-épreuve : le défaut vu par x13alx).
# 2. Le bloc de ztphone.c de « #define IMEI_WAIT_MS » à dial (exclue) est
#    compilé par le gcc du PC avec scripts/test-appel-imei.c et le vrai
#    comm.h (chemins de l'état et du tube de zmodemd).
# 3. Dans un espace de noms (unshare -r -m), un tmpfs sur /run tient un faux
#    état de zmodemd (format : docs/materiel/contrat-reseau.md) et son tube.
# Les IMEI sont inventés (règle 3) ; rien n'est écrit hors du tmpfs et du
# dossier temporaire.
set -euo pipefail

IMEI=123456789012345	# inventé, admis par publier-vitrine.sh (pas de contrôle de Luhn dans ce chemin)

if [ "${1:-}" = --dedans ]; then
	T=$2
	mount -t tmpfs tmpfs /run
	mkdir -p /run/ztoscorenetworking
	S=/run/ztoscorenetworking/status
	etat() {	# etat MODEM IMEI SV : un état de zmodemd, ou « - » : pas d'état
		rm -f "$S"
		[ "$1" = - ] && return
		printf 'modem=%s\nsim=ready\noperator=Free\nbars=4\nregistered=home\ntech=4G\nairplane=0\ndata=0\ndata_on=0\ncall=idle\ncall_number=\ncall_result=\nnet_mode=lte\nsim_retries=\nsim_pin=\nimei=%s\nimei_sv=%s\n' \
			"$1" "$2" "$3" > "$S"
	}
	tube() { rm -f /run/ztoscorenetworking.ctl; [ "$1" = oui ] && mkfifo /run/ztoscorenetworking.ctl; return 0; }
	cas() {	# cas NOM ARBRE ARGS...
		local nom=$1 arbre=$2
		shift 2
		mkdir -p "$T/run-$nom"
		XDG_RUNTIME_DIR=$T/run-$nom "$T/imei-$arbre" "$@" > "$T/out-$nom.txt"
	}
	tube oui
	etat "en ligne" $IMEI 01; cas inscrit avec code -
	etat "en ligne" $IMEI ""; cas sans-sv avec code -
	etat "en ligne" "" ""; cas pas-encore avec code -
	etat "en ligne" "" ""; cas attente-15s avec attente 16002
	etat "en ligne" $IMEI 01; cas arrive avec attente 500
	etat "en ligne" "${IMEI:0:14}" 01; cas court avec code -
	etat "en ligne" "01234567890123A" 01; cas lettre avec code -
	etat demarrage "" ""; cas demarrage avec code -
	etat redemarrage $IMEI 01; cas redemarrage avec code -
	etat arrete "" ""; cas arrete avec code -
	etat panne "" ""; cas panne avec code -
	etat - "" ""; cas sans-etat avec code -
	tube non
	etat "en ligne" $IMEI 01; cas sans-tube avec code -
	etat "en ligne" $IMEI 01; cas sans-tube-sans0121 sans code -
	exit 0
fi

SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
P=$SRC/devices/samsung-beyond1lte/patches/ztmetro
ok=0 ko=0
pass() { ok=$((ok + 1)); echo "OK $*"; }
fail() { ko=$((ko + 1)); echo "KO $*"; }
check() { local q=$1; shift; if "$@"; then pass "$q"; else fail "$q"; fi; }
die() { echo "test-appel-imei : $*" >&2; exit 2; }

[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
command -v unshare > /dev/null || die "unshare absent"
CC=${CC:-gcc}
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-imei.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT

for a in avec sans; do
	mkdir -p "$T/$a"
	git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$T/$a"
	for p in "$P"/0*.patch; do
		[ $a = sans ] && [ "$(basename "$p")" \> 0121 ] && continue
		patch -d "$T/$a/ztmetro" -p1 --forward --fuzz=0 -s < "$p" || die "$(basename "$p") ne s'applique pas ($a)"
	done
	Z=$T/$a/ztmetro
	sed -n '/^#define IMEI_WAIT_MS /,/^static void dial(const char \*who) {$/p' "$Z/phone/ztphone.c" | sed '$d' \
		> "$T/$a/ztphone-imei.inc"
	"$CC" -O2 -Wall -I"$T/$a" -I"$Z/core" -I"$Z/comm" -o "$T/imei-$a" \
		"$SRC/scripts/test-appel-imei.c" 2> "$T/w-$a" || { cat "$T/w-$a"; die "compilation ($a)"; }
done
Z=$T/avec/ztmetro
ZPH=$Z/phone/ztphone.c
check "0121 s'applique après 0001 à 0120, à --fuzz=0" test -s "$ZPH"
check "bloc extrait : modem_now, report_imei, imei_forget, note_clear, imei_take, imei_code" bash -c \
	'for f in modem_now report_imei imei_forget note_clear imei_take imei_code; do
		grep -q "^static [a-z_ ]*$f(" "$1" || exit 1; done' _ "$T/avec/ztphone-imei.inc"
check "compilé sans avertissement" test ! -s "$T/w-avec"
check "0121 : l'état du modem est modem= de l'état publié (« en ligne »)" bash -c \
	'f=$(sed -n "/^static enum modem_is modem_now(void) {/,/^}/p" "$1") &&
	 grep -qF "modem_value(\"modem\", m, sizeof(m));" <<<"$f" && grep -qF "if (!strcmp(m, \"en ligne\")) return MODEM_ON;" <<<"$f"' _ "$ZPH"
check "0121 : *#06# ne juge plus le modem à l'ouverture du tube" bash -c \
	'! sed -n "/^static void imei_code(void) {/,/^}/p" "$1" | grep -qF "bool asked = modem_tell"' _ "$ZPH"
check "0121 : plus de fichier ztphone-imei (zcell) dans le code" bash -c \
	'! grep -v "^ \*" "$1" | grep -qF "ztphone-imei"' _ "$ZPH"
check "0121 : l'IMEI lu sans stdio (open, read), la copie effacée" bash -c \
	'f=$(sed -n "/^static void report_imei(/,/^}/p" "$1") &&
	 grep -qF "int fd = open(MODEM_STATUS, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);" <<<"$f" &&
	 grep -qF "explicit_bzero(buf, sizeof(buf));" <<<"$f" && ! grep -q "fopen\|fgets" <<<"$f"' _ "$ZPH"
check "0121 : un appel touché modem éteint ou en démarrage le dit sur le clavier" bash -c \
	'sed -n "/^static void dial(const char \*who) {/,/^}/p" "$1" | grep -qF "keypad_note = modem_off_note(m, \"Modem off: no calls\", \"Modem starting: no calls yet\");"' _ "$ZPH"
for k in "Modem off: IMEI unavailable" "Modem starting: IMEI not available yet" "Modem off: no calls" \
		"Modem starting: no calls yet" "IMEI asked of the modem" "IMEI, from the modem" "The modem gave no IMEI"; do
	check "« $k » traduit (fr, de) et dessiné" bash -c \
		'grep -qF "{ \"$1\", " "$2/core/ztlang-fr.h" && grep -qF "{ \"$1\", " "$2/core/ztlang-de.h" && grep -qF "\"$1\"" "$3"' _ "$k" "$Z" "$ZPH"
done
check "« No answer from the modem » retiré des tables (plus utilisé)" bash -c \
	'! grep -qF "No answer from the modem" "$1/core/ztlang-fr.h" "$1/core/ztlang-de.h" "$1/phone/ztphone.c"' _ "$Z"

unshare -r -m bash "${BASH_SOURCE[0]}" --dedans "$T"

o() { head -n1 "$T/out-$1.txt"; }
a() { sed -n 2p "$T/out-$1.txt"; }
L="IMEI, from the modem"
check "inscrit : l'IMEI de l'état, avec SV, « imei » envoyé sur le tube" \
	test "$(o inscrit)" = "note=[$L · SV 01] shown=[$IMEI] line=[$L · SV 01] asked=0 sent=[imei]"
check "inscrit : oublié à la touche suivante" test "$(a inscrit)" = "after shown=[] line=[] asked=0"
check "sans SV : l'IMEI seul" test "$(o sans-sv)" = "note=[$L] shown=[$IMEI] line=[$L] asked=0 sent=[imei]"
check "pas encore dans l'état : demandé, attendu" \
	test "$(o pas-encore)" = "note=[IMEI asked of the modem] shown=[] line=[] asked=1 sent=[imei]"
check "toujours rien après 15 s : « le modem n'a pas donné l'IMEI »" \
	test "$(o attente-15s)" = "note=[The modem gave no IMEI] shown=[] line=[] asked=0 sent=[]"
check "arrivé pendant l'attente : affiché" test "$(o arrive)" = "note=[$L · SV 01] shown=[$IMEI] line=[$L · SV 01] asked=0 sent=[]"
check "14 chiffres : pas un IMEI" test "$(o court)" = "note=[IMEI asked of the modem] shown=[] line=[] asked=1 sent=[imei]"
check "une lettre : pas un IMEI" test "$(o lettre)" = "note=[IMEI asked of the modem] shown=[] line=[] asked=1 sent=[imei]"
check "modem en démarrage : dit, rien envoyé" \
	test "$(o demarrage)" = "note=[Modem starting: IMEI not available yet] shown=[] line=[] asked=0 sent=[]"
check "modem en redémarrage : dit, l'IMEI d'avant pas montré, rien envoyé" \
	test "$(o redemarrage)" = "note=[Modem starting: IMEI not available yet] shown=[] line=[] asked=0 sent=[]"
for c in arrete panne sans-etat; do
	check "modem $c : « modem éteint », rien envoyé" \
		test "$(o $c)" = "note=[Modem off: IMEI unavailable] shown=[] line=[] asked=0 sent=[]"
done
check "sans tube, modem inscrit : l'IMEI de l'état quand même (le défaut vu par x13alx)" \
	test "$(o sans-tube)" = "note=[$L · SV 01] shown=[$IMEI] line=[$L · SV 01] asked=0 sent=[]"
check "contre-épreuve, sans 0121 : même état, « modem éteint, IMEI indisponible » (le défaut reproduit)" \
	test "$(o sans-tube-sans0121)" = "note=[Modem off: IMEI unavailable] shown=[] line=[] asked=0 sent=[]"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
