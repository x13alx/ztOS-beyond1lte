#!/bin/bash
# san-messages-s02.sh : les essais de Messages (applis/messages, shell 2)
# sous AddressSanitizer + UBSan, puis sous ThreadSanitizer, chacun dans son
# propre dossier de construction (rien ne se mêle à la construction ordinaire).
# Les fuites de pango et de fontconfig (caches gardés jusqu'à la fin) ne
# comptent pas : seule une pile qui passe par applis/messages/ en fait une.
# ThreadSanitizer : exclusions du shell 6 (applis/commun/tests/tsan.supp).
# Dans WSL, sans root, depuis n'importe où. Dernière ligne : « == N OK, N KO ».
# Écrit pour ztOS beyond1lte, 2026-12-14 (0.6, shell 2, suite 1).
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
cd "$SRC/applis" || exit 2
SC=$(ls commun/*.c commun/*/*.c | grep -v -e '^commun/tests/' -e '^commun/test/' | tr '\n' ' ')
BASE="$(dirname "$(bash "$SRC/scripts/banc-natif.sh" sorties)")"
J=$(mktemp -d)
ok=0 ko=0
note() { if [ "$1" = 0 ]; then ok=$((ok + 1)); echo "OK $2"; else ko=$((ko + 1)); echo "KO $2"; fi; }

# --- AddressSanitizer + UBSan ---
O="$BASE-asan"
# premier passage sans la recherche de fuites : les erreurs de mémoire, et le
# bilan du test (le rapport de fuites, lui, clôt le programme avant que sa
# sortie soit écrite) ; second passage : les fuites seules
ASAN_OPTIONS=detect_leaks=0 bash "$SRC/scripts/banc-natif.sh" applis "O=$O" SRC_COMMUN="$SC" \
	"CFLAGS=-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined" \
	check-messages > "$J/asan-erreurs.log" 2>&1
code=$?
grep -E "^== [0-9]+ OK" "$J/asan-erreurs.log" | sed 's/^/  asan, erreurs : /'
grep "^KO " "$J/asan-erreurs.log"
ASAN_OPTIONS=detect_leaks=1 bash "$SRC/scripts/banc-natif.sh" applis "O=$O" SRC_COMMUN="$SC" \
	"CFLAGS=-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined" \
	check-messages > "$J/asan.log" 2>&1
cat "$J/asan-erreurs.log" >> "$J/asan.log"
erreurs=$(grep -c -E "ERROR: AddressSanitizer: (heap|stack|global|use-after|double-free|attempting)|runtime error:" "$J/asan.log")
# une fuite à nous : un bloc de fuite dont la pile passe par applis/messages/ sans pango ni fontconfig
nos_fuites=$(awk '/^(Direct|Indirect) leak/ { b = $0; nous = 0; next }
	/^ *#/ { b = b "\n" $0; if ($0 ~ /messages\/(donnees|recherche|pages|exemples|tuile|main)\.c/) nous = 1; next }
	/^$/ { if (nous && b !~ /pango|fontconfig|Fc[A-Z]|g_malloc|g_slice|cairo_|harfbuzz|hb_/) n++; b = ""; nous = 0 }
	END { print n + 0 }' "$J/asan.log")
kos=$(grep -c "^KO " "$J/asan-erreurs.log")
grep -q -E "^== [0-9]+ OK, 0 KO" "$J/asan-erreurs.log" || erreurs=$((erreurs + kos + 1))
note $(( erreurs + nos_fuites > 0 ? 1 : 0 )) "ASan + UBSan : $erreurs erreur(s), $nos_fuites fuite(s) passant par Messages (hors caches de pango et fontconfig)"
[ "$erreurs" = 0 ] || grep -m 5 -A 12 -E "ERROR: AddressSanitizer|runtime error:" "$J/asan.log" | head -40
[ "$code" = 0 ] || note 1 "ASan : le passage sans fuites sort en échec (code $code)"

# --- ThreadSanitizer ---
O="$BASE-tsan-s02"
export TSAN_OPTIONS="suppressions=$SRC/applis/commun/tests/tsan.supp halt_on_error=0 second_deadlock_stack=1 report_signal_unsafe=0"
bash "$SRC/scripts/banc-natif.sh" applis "O=$O" SRC_COMMUN="$SC" \
	"CFLAGS=-O1 -g -fsanitize=thread -fno-omit-frame-pointer" "$O/messages/tests/test-messages" > "$J/tsan-construire.log" 2>&1 ||
	{ tail -n 15 "$J/tsan-construire.log"; note 1 "TSan : construction"; echo "== $ok OK, $ko KO"; exit 1; }
M="$J/maison"; mkdir -p "$M/.config/ztmetro" "$J/sorties"
echo "language = fr" > "$M/.config/ztmetro/config"
( cd "$J" && bash "$SRC/scripts/banc-natif.sh" lancer env -u XDG_DATA_HOME -u XDG_RUNTIME_DIR HOME="$M" \
	ZC_TEST_SORTIE="$J/sorties" setarch -R "$O/messages/tests/test-messages" ) > "$J/tsan.log" 2>&1
code=$?
alertes=$(grep -c "WARNING: ThreadSanitizer" "$J/tsan.log")
grep -E "^== [0-9]+ OK" "$J/tsan.log" | sed 's/^/  tsan : /'
note $(( code != 0 || alertes != 0 ? 1 : 0 )) "ThreadSanitizer : code $code, $alertes alerte(s)"
[ "$alertes" = 0 ] || grep -m 3 -A 20 "WARNING: ThreadSanitizer" "$J/tsan.log" | head -60
[ "$code" = 0 ] || { grep -E "^KO" "$J/tsan.log"; tail -n 8 "$J/tsan.log"; }
rm -rf "${J:?}"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
