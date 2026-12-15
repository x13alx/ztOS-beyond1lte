#!/bin/bash
# sim-socle-asan.sh : toutes les simulations du socle (shell 11) sous
# AddressSanitizer et UndefinedBehaviorSanitizer, sur le modèle du banc du
# shell 6 (applis/commun/tests/asan.sh). Les simulations incluent le vrai
# code (cœur ACPM de Linux 7.3.7 corrigé, rtc-s5m, sec-acpm, nos pilotes de
# fréquence, du G3D, des horloges des capteurs, zt-dvfs-table.h) : c'est ce
# code-là qui passe sous les sanitizers. Aucun script de simulation n'est
# modifié : un « gcc » placé en tête du PATH ajoute les options, et
# UBSan arrête le programme à la première erreur (le banc la voit alors
# comme un KO). ThreadSanitizer : sans objet, chaque simulation n'a qu'un
# fil ; la concurrence du code noyau est vue à la lecture (verrous).
# Dans WSL, une minute environ. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-14.
#
#   bash scripts/sim-socle-asan.sh
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d) || exit 2
trap 'rm -rf -- "${T:?}"' EXIT
mkdir -p "$T/bin"
G=$(command -v gcc) || { echo "gcc introuvable"; exit 2; }
cat > "$T/bin/gcc" <<EOF
#!/bin/sh
exec "$G" -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined "\$@"
EOF
chmod +x "$T/bin/gcc"
export ASAN_OPTIONS="detect_leaks=0:abort_on_error=0:halt_on_error=1"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=1"
KO=0
for s in sim-socle-w1w3 sim-socle-w2w4 sim-socle-w4d sim-socle-w7 sim-socle-w8 sim-socle-w8g sim-socle-cis; do
	[ -f "$R/scripts/$s.sh" ] || continue
	PATH="$T/bin:$PATH" bash "$R/scripts/$s.sh" > "$T/$s.log" 2>&1
	rc=$?
	r=$(grep -cE "ERROR: AddressSanitizer|runtime error:" "$T/$s.log")
	if [ $rc = 0 ] && [ "$r" = 0 ]; then
		echo "OK  $s : $(tail -n 1 "$T/$s.log")"
	else
		KO=$((KO + 1))
		echo "KO  $s : code $rc, $r rapport(s)"
		grep -E -A10 "ERROR: AddressSanitizer|runtime error:" "$T/$s.log" | head -30
		grep -E "^KO" "$T/$s.log" | head -5
	fi
done
# le banc de la revue du shell 13 (code 0 attendu sur la prise corrigée) n'est
# pas rejoué ici : il demande le fichier du shell 13
if [ "$KO" = 0 ]; then echo "ASAN UBSAN CONFORME (simulations du socle)"; else echo "ASAN UBSAN : $KO simulation(s) à regarder"; exit 1; fi
