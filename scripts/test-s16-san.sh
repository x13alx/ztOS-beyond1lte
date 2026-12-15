#!/bin/bash
# test-s16-san : tout le code C du shell 16 qui tourne en espace utilisateur
# (zbt, bt-test, bt-sco-lire, mm-sonde, zhfp et son banc), sous
# AddressSanitizer + UndefinedBehaviorSanitizer, puis sous ThreadSanitizer.
# Dans WSL, < 1 min. Aucun de ces programmes n'a de fil (une boucle poll
# chacun) : TSan est passé parce que la suite le demande, il ne doit rien voir.
# Les pilotes du noyau (correctifs du s6sy761, zshub) ne s'y prêtent pas : ils
# sont compilés W=1 par leurs essais.
# Écrit pour ztOS beyond1lte, 2026-12-14 (shell 16, suite 1).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
passe() {	# passe NOM DRAPEAUX SCRIPT
	local n=$1 d=$2 s=$3 bilan r
	SAN_FLAGS=$d bash "$SRC/scripts/$s" > "$T/$n.log" 2>&1
	r=$?
	bilan=$(grep -E '^== [0-9]+ OK' "$T/$n.log" | tail -n 1)
	if [ "$r" = 0 ] && ! grep -qE 'ERROR: (Address|Leak)Sanitizer|runtime error:|WARNING: ThreadSanitizer' "$T/$n.log"; then
		ok=$((ok+1)); echo "OK  $n : $bilan, aucun rapport"
	else
		ko=$((ko+1)); echo "KO  $n (code $r) : $bilan"
		grep -E -A12 'ERROR: |runtime error:|WARNING: ThreadSanitizer|^KO' "$T/$n.log" | head -40 | sed 's/^/    /'
	fi
}
ASAN="-fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all"
TSAN="-fsanitize=thread -fno-omit-frame-pointer"
export ASAN_OPTIONS=detect_leaks=1 UBSAN_OPTIONS=print_stacktrace=1
for p in "applis-bt test-applis-bt.sh" "hfp test-s16-hfp.sh" "bouton test-s16-bouton.sh" "zhfp test-s16-zhfp.sh"; do
	set -- $p
	passe "$1-asan" "$ASAN" "$2"
done
# TSan : setarch -R, comme tsan.sh du shell 6 (l'espace d'adresses aléatoire le gêne)
if command -v setarch > /dev/null && setarch -R true 2> /dev/null; then
	for p in "applis-bt test-applis-bt.sh" "bouton test-s16-bouton.sh" "zhfp test-s16-zhfp.sh"; do
		set -- $p
		SAN_FLAGS=$TSAN setarch -R bash "$SRC/scripts/$2" > "$T/$1-tsan.log" 2>&1
		r=$?
		if [ "$r" = 0 ] && ! grep -q 'WARNING: ThreadSanitizer' "$T/$1-tsan.log"; then
			ok=$((ok+1)); echo "OK  $1-tsan : $(grep -E '^== [0-9]+ OK' "$T/$1-tsan.log" | tail -n 1), aucune alerte"
		else
			ko=$((ko+1)); echo "KO  $1-tsan (code $r)"; grep -A12 'WARNING: ThreadSanitizer\|^KO' "$T/$1-tsan.log" | head -30 | sed 's/^/    /'
		fi
	done
else
	echo "AV  TSan : setarch -R indisponible"
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
