#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# test-revue-zbt : la revue croisée de zbt (applis/commun/bt.c, shell 16) par
# le shell 5 (vague 2 de la 0.6). zbt tel quel, un faux bluetoothd à trois
# cas (test-parametres-06.d/faux-bluez.c), un client (revue-zbt.c), sur un bus
# privé (dbus-run-session). Natif, sans root, quelques secondes.
#   scripts/test-revue-zbt.sh            les trois cas
# libsystemd : par pkg-config (banc natif du shell 3 : eval "$(scripts/banc-natif.sh env)").
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
D=$SRC/scripts/test-parametres-06.d
command -v dbus-run-session > /dev/null || { echo "dbus-run-session absent"; echo "== 0 OK, 1 KO"; exit 1; }
[ -f "$SRC/scripts/banc-natif.sh" ] && ! pkg-config --exists libsystemd 2> /dev/null && eval "$(bash "$SRC/scripts/banc-natif.sh" env 2> /dev/null)"
pkg-config --exists libsystemd 2> /dev/null || { echo "libsystemd introuvable (pkg-config) : banc natif du shell 3 ?"; echo "== 0 OK, 1 KO"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-revue-zbt.XXXXXX")
trap 'rm -rf "${T:?}"' EXIT
L=$(pkg-config --cflags --libs libsystemd)
# shellcheck disable=SC2086
gcc -std=gnu11 -O1 -g -Wall -o "$T/faux-bluez" "$D/faux-bluez.c" $L &&
	gcc -std=gnu11 -O1 -g -Wall -I"$SRC/applis/commun" -o "$T/revue-zbt" "$D/revue-zbt.c" "$SRC/applis/commun/bt.c" $L ||
	{ echo "== 0 OK, 1 KO (compilation)"; exit 1; }
ok=0 ko=0
for cas in noms meurt silence; do
	echo "== cas $cas"
	FAUX_CAS=$cas timeout 60 dbus-run-session -- sh -c '"$1" 2> "$3" & sleep 0.3; "$2" "$4"; c=$?; kill $! 2>/dev/null; exit $c' \
		sh "$T/faux-bluez" "$T/revue-zbt" "$T/faux-$cas.log" "$cas" > "$T/$cas.out" 2>&1
	grep -v "inotify" "$T/$cas.out"
	sed 's/^/    [faux] /' "$T/faux-$cas.log"
	n=$(sed -n 's/^== \([0-9]*\) OK, \([0-9]*\) KO$/\1 \2/p' "$T/$cas.out")
	ok=$((ok + ${n%% *}))
	ko=$((ko + ${n##* }))
done
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
