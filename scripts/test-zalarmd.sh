#!/bin/bash
# test-zalarmd : zalarmd (alarmes et minuteurs, ztOS 0.6, ligne 6.8) au banc,
# sans téléphone et sans RTC : essai unitaire du calcul des échéances, puis le
# vrai service avec son heure simulée (applis/zalarmd/tests/banc.sh), puis le
# fragment couche.d/50-zalarmd.sh sur une fausse racine et ses pièges.
#
#   scripts/test-zalarmd.sh            tout (environ 80 s)
#   scripts/test-zalarmd.sh --rapide   sans les parties qui attendent (3 s)
#
# Dans WSL, gcc du PC, sans root. Le banc natif du shell 3 donne les en-têtes
# de SQLite (scripts/banc-natif.sh) ; rien n'est écrit hors d'un dossier
# temporaire. Écrit pour ztOS beyond1lte, 2026-12-14 (shell 23).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
FRAG=$SRC/devices/samsung-beyond1lte/couche.d/50-zalarmd.sh
RAPIDE=
[ "${1:-}" = --rapide ] && RAPIDE=--rapide
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@" > /dev/null 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (résultat : $r, attendu $a)"; ko=$((ko + 1)); fi
}

if [ -x "$SRC/scripts/banc-natif.sh" ] && v=$("$SRC/scripts/banc-natif.sh" env 2> /dev/null); then
	eval "$v"
fi

echo "== le service au banc"
sortie=$("$SRC/applis/zalarmd/tests/banc.sh" $RAPIDE 2>&1)
code=$?
printf '%s\n' "$sortie" | grep -E '^(==|FAUTE|test-echeance|banc de zalarmd)' | grep -v '^== [0-9]* OK'
bilan=$(printf '%s\n' "$sortie" | sed -n 's/^== \([0-9]*\) OK, \([0-9]*\) KO$/\1 \2/p' | tail -n 1)
if [ -n "$bilan" ]; then
	ok=$((ok + ${bilan% *})) ko=$((ko + ${bilan#* }))
fi
[ "$code" = 0 ] || { [ -n "$bilan" ] && [ "${bilan#* }" != 0 ]; } || { echo "KO  banc.sh : code $code"; ko=$((ko + 1)); }

echo "== le fragment de la couche"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-zalarmd.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
# les outils de layer.sh dont le fragment se sert
die() { echo "die: $*" >&2; exit 1; }
pose_seule() { ( pose_zalarmd ); }	# die arrête la sous-coquille seulement
dans_R() { case $1 in "$R"/*) return 0 ;; *) return 1 ;; esac; }
attendu oui "fragment : syntaxe" bash -n "$FRAG"
attendu non "fragment : aucun code hors d'une fonction" grep -nvE '^($|#|[a-z_]+\(\) \{$|\}$|	)' "$FRAG"
# shellcheck source=/dev/null
. "$FRAG"
racine() {	# racine DOSSIER : ce que make install de applis/ pose
	mkdir -p "$1/usr/local/bin" "$1/usr/lib/systemd/user" "$1/etc/systemd/user"
	printf '#!/bin/sh\n' > "$1/usr/local/bin/zalarmd"
	printf '#!/bin/sh\n' > "$1/usr/local/bin/zalarm"
	install -m644 "$SRC/applis/zalarmd/zalarmd.service" "$SRC/applis/zalarmd/zalarmd.socket" "$1/usr/lib/systemd/user/"
}
R=$T/bonne
racine "$R"
attendu oui "pose sur une racine propre" pose_seule
attendu oui "contrôle de la racine posée" controle_zalarmd "$R"
attendu oui "pose répétée sans faute" pose_seule
attendu oui "contrôle après une pose répétée" controle_zalarmd "$R"
attendu non "contrôle d'une racine vide" controle_zalarmd "$T/vide"
piege() {	# piege NOM : une racine bonne, à abîmer
	R=$T/$1
	racine "$R"
	pose_seule > /dev/null 2>&1
	echo "$R"
}
p=$(piege sans-lien); rm -f "$p/etc/systemd/user/sockets.target.wants/zalarmd.socket"
attendu non "piège : socket pas activé" controle_zalarmd "$p"
p=$(piege toujours); sed -i 's/^Restart=on-failure$/Restart=always/' "$p/usr/lib/systemd/user/zalarmd.service"
attendu non "piège : Restart=always" controle_zalarmd "$p"
p=$(piege capacite); echo 'AmbientCapabilities=CAP_SYS_ADMIN' >> "$p/usr/lib/systemd/user/zalarmd.service"
attendu non "piège : une capacité de plus que CAP_WAKE_ALARM" controle_zalarmd "$p"
p=$(piege sans-reveil); sed -i '/^AmbientCapabilities=CAP_WAKE_ALARM$/d' "$p/usr/lib/systemd/user/zalarmd.service"
attendu non "piège : CAP_WAKE_ALARM retirée (plus de réveil)" controle_zalarmd "$p"
p=$(piege systeme); mkdir -p "$p/etc/systemd/system"; : > "$p/etc/systemd/system/zalarmd.service"
attendu non "piège : service du système (root)" controle_zalarmd "$p"
p=$(piege droits); chmod 644 "$p/usr/local/bin/zalarmd"
attendu non "piège : zalarmd pas exécutable" controle_zalarmd "$p"
p=$(piege lien); rm -f "$p/usr/local/bin/zalarm"; ln -s /bin/true "$p/usr/local/bin/zalarm"
attendu non "piège : zalarm remplacé par un lien" controle_zalarmd "$p"
R=$T/manque; racine "$R"; rm -f "$R/usr/lib/systemd/user/zalarmd.socket"
attendu non "pose refusée sans le socket" pose_seule

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
