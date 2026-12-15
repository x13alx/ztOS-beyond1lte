#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 24 : le code C de Musique (applis/musique, applis/zmusiqued)
# sous ASan et UBSan, puis sous ThreadSanitizer. Constructions à part (dossier
# du banc suivi de « -asan24 » ou « -tsan24 ») : la construction ordinaire
# n'est pas touchée. Modèle : scripts/sanitizers-s03.sh (shell 3) et
# applis/commun/tests/tsan.sh (shell 6).
#
#   bash scripts/sanitizers-s24.sh        (dans WSL, racine du dépôt ; 2 min environ)
#
# 1. ASan/UBSan : test-musique, test-tri, test-file ; puis le démon zmusiqued
#    construit avec ASan, sous ses bancs Python (socket, appel, MPRIS, charge
#    réduite à 2 000 morceaux) : chaque processus du démon écrit son rapport
#    dans un fichier (log_path), compté à la fin. Le vrai moteur (libmpv, non
#    instrumentée, fils à elle) n'y passe pas : test-mpv reste hors sanitizers.
# 2. TSan : test-musique (fil des listes du cœur, fil de travail) et test-file.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$RACINE" || exit 2
export BANC_NATIF=${BANC_NATIF:-$HOME/banc-natif}
S=$(scripts/banc-natif.sh sorties | tail -1)
mauvais=0

# ---- 1. ASan et UBSan ----
O="$(dirname "$S")-asan24"
F="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-omit-frame-pointer"
ESSAIS="musique/tests/test-musique musique/tests/test-tri zmusiqued/tests/test-file"
cibles="$O/bin/zmusiqued"
for t in $ESSAIS; do cibles="$cibles $O/$t"; done
# shellcheck disable=SC2086
if ! scripts/banc-natif.sh applis "O=$O" "CFLAGS=$F" $cibles > "$O.construire.log" 2>&1; then
	tail -20 "$O.construire.log"
	echo "ASAN : construction ratée"
	exit 1
fi
export LSAN_OPTIONS="suppressions=$RACINE/scripts/lsan-s03.supp:print_suppressions=0"
export UBSAN_OPTIONS=print_stacktrace=1
for t in $ESSAIS; do
	j="$O/$(basename "$t").log"
	ASAN_OPTIONS=detect_leaks=1:abort_on_error=0 \
		scripts/banc-natif.sh lancer bash applis/outils/lancer-test.sh "$O" "$O/$t" > "$j" 2>&1
	code=$?
	alertes=$(grep -cE "ERROR: AddressSanitizer|ERROR: LeakSanitizer|runtime error:" "$j")
	echo "asan $(basename "$t") : code $code, $alertes alerte(s) ; $(grep -hE '^(REUSSI|ECHEC) ' "$j")"
	[ "$code" = 0 ] && [ "$alertes" = 0 ] || { mauvais=1; echo "  journal : $j"; }
done

# le démon sous ses bancs : un rapport par processus, dans $R
R="$O/rapports-demon"
mkdir -p "$R"
find "$R" -maxdepth 1 -name 'asan.*' -delete
export ASAN_OPTIONS="detect_leaks=1:abort_on_error=0:log_path=$R/asan"
T=applis/zmusiqued/tests
for b in "test-demon.py" "test-appel.py" "test-balayage.py" "test-charge.py 2000"; do
	nom=${b%% *}
	plus=${b#"$nom"}
	# shellcheck disable=SC2086
	if scripts/banc-natif.sh lancer python3 "$T/$nom" "$O/bin" $plus > "$O/demon-$nom.log" 2>&1; then
		echo "asan zmusiqued sous $nom : bancs bons"
	else
		mauvais=1
		echo "asan zmusiqued sous $nom : bancs en échec ; journal : $O/demon-$nom.log"
	fi
done
if scripts/banc-natif.sh lancer dbus-run-session -- python3 $T/test-mpris.py "$O/bin" > "$O/demon-test-mpris.log" 2>&1; then
	echo "asan zmusiqued sous test-mpris.py : bancs bons"
else
	mauvais=1
	echo "asan zmusiqued sous test-mpris.py : bancs en échec ; journal : $O/demon-test-mpris.log"
fi
unset ASAN_OPTIONS
rapports=$(grep -lE "ERROR: AddressSanitizer|ERROR: LeakSanitizer|runtime error:" "$R"/asan.* 2>/dev/null | wc -l)
echo "asan zmusiqued : $(ls "$R" | wc -l) rapport(s) écrit(s), $rapports avec une alerte"
[ "$rapports" = 0 ] || { mauvais=1; grep -lE "ERROR|runtime error:" "$R"/asan.* | head -5; }

# ---- 2. ThreadSanitizer ----
O="$(dirname "$S")-tsan24"
export TSAN_OPTIONS="suppressions=$RACINE/applis/commun/tests/tsan.supp halt_on_error=0 second_deadlock_stack=1 report_signal_unsafe=0"
for t in musique/tests/test-musique zmusiqued/tests/test-file; do
	if ! scripts/banc-natif.sh applis "O=$O" "CFLAGS=-O1 -g -fsanitize=thread -fno-omit-frame-pointer" \
		"$O/$t" > "$O.construire.log" 2>&1; then
		tail -20 "$O.construire.log"
		echo "TSAN : construction ratée"
		exit 1
	fi
	j="$O/$(basename "$t").log"
	scripts/banc-natif.sh lancer setarch -R bash applis/outils/lancer-test.sh "$O" "$O/$t" > "$j" 2>&1
	code=$?
	alertes=$(grep -c "WARNING: ThreadSanitizer" "$j")
	echo "tsan $(basename "$t") : code $code, $alertes alerte(s) ; $(grep -hE '^(REUSSI|ECHEC) ' "$j")"
	[ "$code" = 0 ] && [ "$alertes" = 0 ] || { mauvais=1; echo "  journal : $j"; }
done

[ "$mauvais" = 0 ] && echo "SANITIZERS CONFORMES" || echo "SANITIZERS : à regarder"
exit "$mauvais"
