#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 3 (scripts/test-applis-natif.sh, demande du shell 1) : applis/ compilé et testé au banc natif x86-64
# (scripts/banc-natif.sh applis : correctifs du worktree appliqués, cœur et
# commun/ compilés une fois, tests de chaque dossier), compté en OK et KO.
# Sans banc posé (scripts/banc-natif.sh installer), l'essai est sauté et le
# dit (AV). Quelques secondes ; rien n'est écrit dans le dépôt.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
if ! bash "$SRC/scripts/banc-natif.sh" verifier >/dev/null 2>&1; then
	echo "AV  banc natif absent (scripts/banc-natif.sh installer) : applis/ non essayé"
	echo "== 0 OK, 0 KO, 1 AV"
	exit 0
fi
J=$(mktemp)
trap 'rm -f "$J"' EXIT
bash "$SRC/scripts/banc-natif.sh" applis > "$J" 2>&1
rc=$?
ok=$(grep -c '^OK ' "$J")
ko=$(grep -c '^KO ' "$J")
grep -E '^(OK|KO) |^(REUSSI|ECHEC) ' "$J"
if [ $rc -ne 0 ] || ! grep -q '^APPLIS_TESTS_OK$' "$J"; then
	tail -20 "$J"
	echo "KO  applis/ : compilation ou tests en échec (code $rc)"
	ko=$((ko + 1))
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
