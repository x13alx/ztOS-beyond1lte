#!/bin/bash
# charge-messages-s02.sh : l'essai de charge de Messages
# (applis/messages/tests/test-charge.c) : 2 000 conversations, 50 000
# messages ; temps et mémoire de chaque étape. Banc natif du shell 3, dans
# WSL, sans root. Une minute environ. Écrit pour ztOS beyond1lte, 2026-12-14.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
cd "$SRC/applis" || exit 2
SC=$(ls commun/*.c commun/*/*.c | grep -v -e '^commun/tests/' -e '^commun/test/' | tr '\n' ' ')
O="$(dirname "$(bash "$SRC/scripts/banc-natif.sh" sorties)")"
bash "$SRC/scripts/banc-natif.sh" applis SRC_COMMUN="$SC" "$O/messages/tests/test-charge" > /tmp/charge-s02-construire.log 2>&1 ||
	{ tail -n 15 /tmp/charge-s02-construire.log; echo "== 0 OK, 1 KO"; exit 1; }
M=$(mktemp -d)
mkdir -p "$M/.config/ztmetro" "$M/sorties"
echo "language = fr" > "$M/.config/ztmetro/config"
bash "$SRC/scripts/banc-natif.sh" lancer env -u XDG_DATA_HOME -u XDG_RUNTIME_DIR HOME="$M" ZC_TEST_SORTIE="$M/sorties" \
	MESSAGES_CHARGE=1 "$O/messages/tests/test-charge"
code=$?
rm -rf "${M:?}"
exit "$code"
