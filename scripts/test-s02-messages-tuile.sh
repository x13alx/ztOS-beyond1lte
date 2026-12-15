#!/bin/bash
# test-s02-messages-tuile.sh : le fragment de la couche du shell 2 pour la
# tuile vivante de Messages (couche.d/71-s02-messages-tuile.sh et ses deux
# unités de l'utilisateur) : pose dans une fausse racine, contrôle accepté,
# puis chaque écart refusé. Sans root. Écrit pour ztOS beyond1lte, 2026-12-14.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
DEV=$SRC/devices/samsung-beyond1lte
F=$DEV/couche.d/71-s02-messages-tuile.sh
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
verifie() { if eval "$2"; then ok=$((ok + 1)); echo "OK $1"; else ko=$((ko + 1)); echo "KO $1"; fi; }
# shellcheck disable=SC1091
. "$SRC/scripts/fragments-b1lte.sh"
verifie "le fragment passe la vérification des fragments de la couche" 'fragments_couche_verifier "$F" 2>/dev/null'
verifie "le lot s'appelle s02_messages_tuile" '[ "$(fragments_couche_nom "$F")" = s02_messages_tuile ]'
# shellcheck disable=SC1090
. "$F"
die() { echo "die : $*" >&2; exit 1; }
dans_R() { :; }
racine() {
	local r=$T/$1
	mkdir -p "$r/etc/systemd/user"
	cp "$DEV"/overlay/etc/systemd/user/ztmessages-tuile.* "$r/etc/systemd/user/"
	R=$r pose_s02_messages_tuile >/dev/null
	echo "$r"
}
r=$(racine bonne)
verifie "pose puis contrôle : accepté" 'controle_s02_messages_tuile "$r"'
verifie "pose : les deux liens dans default.target.wants" '[ "$(readlink "$r/etc/systemd/user/default.target.wants/ztmessages-tuile.path")" = /etc/systemd/user/ztmessages-tuile.path ]'
verifie "pose sans les unités de la surcouche : refusée" '! ( R=$T/vide; mkdir -p "$R/etc/systemd/user"; pose_s02_messages_tuile >/dev/null )'
piege() {	# piege NOM COMMANDE : une racine posée, puis abîmée
	local r; r=$(racine "$1"); ( cd "$r/etc/systemd/user" && eval "$2" ); echo "$r"
}
r=$(piege sans-lien 'rm default.target.wants/ztmessages-tuile.path');            verifie "lien de l'unité .path manquant : refusé" '! controle_s02_messages_tuile "$r"'
r=$(piege sans-lien-s 'rm default.target.wants/ztmessages-tuile.service');       verifie "lien de l'unité .service manquant : refusé" '! controle_s02_messages_tuile "$r"'
r=$(piege autre-chemin 'sed -i "s|^PathChanged=.*|PathChanged=/tmp/x|" ztmessages-tuile.path'); verifie "dépôt surveillé autre que celui de zmodemd : refusé" '! controle_s02_messages_tuile "$r"'
r=$(piege autre-prog 'sed -i "s|^ExecStart=.*|ExecStart=/bin/sh -c id|" ztmessages-tuile.service'); verifie "autre programme lancé : refusé" '! controle_s02_messages_tuile "$r"'
r=$(piege deux-exec 'echo "ExecStart=/bin/true" >> ztmessages-tuile.service'); verifie "deux ExecStart : refusé" '! controle_s02_messages_tuile "$r"'
r=$(piege root 'sed -i "/^Type=/a User=root" ztmessages-tuile.service');          verifie "lancé en root : refusé" '! controle_s02_messages_tuile "$r"'
r=$(piege minuterie 'sed -i "/^Type=/a Restart=always" ztmessages-tuile.service'); verifie "relancé en boucle : refusé" '! controle_s02_messages_tuile "$r"'
r=$(piege timer 'printf "[Timer]\nOnCalendar=minutely\n" > ztmessages-tuile.timer'); verifie "une minuterie à côté : refusée" '! controle_s02_messages_tuile "$r"'
r=$(piege lien-unite 'mv ztmessages-tuile.path p.vrai && ln -s p.vrai ztmessages-tuile.path'); verifie "unité remplacée par un lien : refusée" '! controle_s02_messages_tuile "$r"'
# systemd lit les deux unités : seules remarques admises, le programme absent
# de ce poste et les droits d'exécution que donne le disque Windows monté
if command -v systemd-analyze >/dev/null 2>&1; then
	r=$(racine verif)
	v=$(systemd-analyze verify "$r/etc/systemd/user/ztmessages-tuile.service" "$r/etc/systemd/user/ztmessages-tuile.path" 2>&1 |
		grep -v -e 'is marked executable' -e 'Command /usr/local/bin/ztmessages is not executable: No such file or directory')
	verifie "systemd-analyze verify : les deux unités se lisent sans autre remarque" '[ -z "$v" ]'
	[ -z "$v" ] || printf '%s\n' "$v" | sed 's/^/    /'
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
