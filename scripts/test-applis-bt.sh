#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14
#
# Banc de zbt (applis/commun/bt.c) : compile en natif et lance bt-test contre
# un faux bluetoothd, sur un bus privé. Rien de matériel, rien d'installé.
# Durée : quelques secondes.
#
#   scripts/test-applis-bt.sh            compile et lance
#   scripts/test-applis-bt.sh --garder   laisse le binaire dans $SORTIE
#
# libsystemd : par pkg-config si le banc natif du shell 3 est là ; sinon les
# en-têtes sd-bus de la racine arm64 de construction (indépendants de
# l'architecture) et la bibliothèque du poste.
set -euo pipefail

ici="$(cd "$(dirname "$0")/.." && pwd)"
src="$ici/applis/commun"
SORTIE="${SORTIE:-$(mktemp -d)}"
garder=0
[ "${1:-}" = "--garder" ] && garder=1

command -v dbus-run-session >/dev/null || { echo "dbus-run-session absent" >&2; exit 2; }

cflags=""
libs=""
if command -v pkg-config >/dev/null && pkg-config --exists libsystemd; then
	cflags="$(pkg-config --cflags libsystemd)"
	libs="$(pkg-config --libs libsystemd)"
else
	racine="${ZT_RACINE_ARM64:-$HOME/src/b1-image/root}"
	[ -f "$racine/usr/include/systemd/sd-bus.h" ] || {
		echo "ni pkg-config libsystemd, ni $racine/usr/include/systemd" >&2
		exit 2
	}
	mkdir -p "$SORTIE/inc/systemd"
	cp "$racine"/usr/include/systemd/*.h "$SORTIE/inc/systemd/"
	lib="$(ls /usr/lib/"$(uname -m)"-linux-gnu/libsystemd.so.0 2>/dev/null || true)"
	[ -n "$lib" ] || { echo "libsystemd.so.0 absente du poste" >&2; exit 2; }
	cflags="-I$SORTIE/inc"
	libs="$lib"
fi

# Le délai d'attente des services est raccourci pour le banc (8 s en service).
# shellcheck disable=SC2086
gcc -std=gnu11 -O1 -g -Wall -Wextra -Werror ${SAN_FLAGS:-} -DZBT_DELAI_SERVICES_MS=400 -DZBT_DELAI_AGENT_MS=300 \
	$cflags -o "$SORTIE/bt-test" \
	"$src/bt.c" "$src/tests/bt-test.c" $libs

set +e
dbus-run-session -- "$SORTIE/bt-test" | tee "$SORTIE/banc.txt"
code=${PIPESTATUS[0]}

# --faire (séance du lot 7) contre le faux bluetoothd d'un autre processus :
# le bus « système » de --faire est le bus privé de la session.
cat > "$SORTIE/faire.sh" <<'EOF'
set -u
B=$1
"$B" --faux 60 > /dev/null &
FAUX=$!
for _ in $(seq 50); do busctl --user status org.bluez > /dev/null 2>&1 && break; sleep 0.1; done
export DBUS_SYSTEM_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS
ok=0; ko=0
cas() {	# cas NOM CODE_ATTENDU MOTIF -- ARGUMENTS
	local n=$1 c=$2 m=$3 sortie r; shift 4
	sortie=$("$B" --faire "$@" 2>&1); r=$?
	if [ "$r" = "$c" ] && grep -qE -- "$m" <<<"$sortie"; then ok=$((ok+1)); echo "OK    faire : $n"
	else ko=$((ko+1)); echo "ECHEC faire : $n (code $r)"; sed 's/^/      /' <<<"$sortie" | tail -5; fi
}
cas "usage" 2 "usage" -- inconnu x
cas "rechercher hors bornes" 2 "1 a 120" -- rechercher 0
cas "alimenter 1" 0 "^issue alimenter - bt_issue_ok$" -- alimenter 1
cas "appels du casque (HFP)" 0 "^issue appels Casque bt_issue_ok$" -- appels Casque
cas "appels d'une enceinte : rien d'envoye" 1 "bt_issue_profil \(rien d'envoye\)" -- appels Enceinte
cas "nom absent" 1 "aucun appareil de ce nom" -- connecter Introuvable
cas "nom ambigu" 1 "plusieurs appareils" -- connecter d0
cas "adresses masquees" 0 "XX:XX:XX:XX:XX:XX" -- appels_fin Casque
cas "appairer : code refuse sans --accepter" 1 "demande confirmer Telephone code=012345 -> refuse" -- appairer Telephone
cas "appairer avec --accepter : jusqu'a la connexion" 0 "^issue connecter Telephone bt_issue_ok$" -- appairer Telephone --accepter
cas "appairage refuse en face" 1 "issue appairer Refus bt_issue_auth_echec" -- appairer Refus
cas "rechercher 2 s" 0 "retenus" -- rechercher 2
# aucune adresse non masquée dans toute une sortie
s=$("$B" --faire connecter Casque 2>&1)
if grep -qE '([0-9A-F]{2}:){5}[0-9A-F]{2}' <<<"$s"; then ko=$((ko+1)); echo "ECHEC faire : adresse en clair"; else ok=$((ok+1)); echo "OK    faire : aucune adresse en clair"; fi
kill "$FAUX" 2> /dev/null; wait "$FAUX" 2> /dev/null
echo "faire : $ok OK, $ko echec(s)"
[ "$ko" = 0 ]
EOF
dbus-run-session -- bash "$SORTIE/faire.sh" "$SORTIE/bt-test" | tee -a "$SORTIE/banc.txt"
code_faire=${PIPESTATUS[0]}
[ "$code" != 0 ] || code=$code_faire
# bilan au format des essais rapides
awk '/^(test-applis-bt|faire) : [0-9]+ OK, [0-9]+ echec/ { o += $3; k += $5 } END { printf "== %d OK, %d KO\n", o, k }' "$SORTIE/banc.txt"
set -e

if [ "$garder" = 1 ]; then
	echo "binaire : $SORTIE/bt-test"
else
	rm -rf "${SORTIE:?}"
fi
exit "$code"
