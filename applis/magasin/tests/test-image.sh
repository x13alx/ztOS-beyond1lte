#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 22 : essai du fragment de couche du magasin
# (devices/samsung-beyond1lte/couche.d/40-s22-magasin.sh) sur de fausses racines : la pose, puis
# le contrôle sur une racine bonne et sur des pièges. Sans root, 1 s.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
#   bash applis/magasin/tests/test-image.sh
set -euo pipefail
DEVROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-magasin.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@" > /dev/null 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (résultat : $r, attendu $a)"; ko=$((ko + 1)); fi
}
die() { echo "arrêt : $*" >&2; exit 1; }
F=$DEVROOT/devices/samsung-beyond1lte/couche.d/40-s22-magasin.sh

# le fragment ne fait rien à la lecture, et n'a que les trois formes de fonctions
attendu oui "lecture du fragment : aucune sortie, aucune écriture" \
	bash -c 'cd "$2" && out=$(. "$1") && [ -z "$out" ] && [ -z "$(ls -A "$2")" ]' _ "$F" "$T"
attendu oui "colonne 0 : vide, commentaire, « nom() { » ou « } »" \
	bash -c '! grep -vE "^([[:blank:]]|$|#|[a-z0-9_]+\(\) \{$|\}$)" "$1"' _ "$F"
attendu oui "le corps des fonctions est indenté par tabulations" \
	bash -c '! grep -E "^ +[^ ]" "$1"' _ "$F"
attendu oui "fonctions : pose_s22_magasin, controle_s22_magasin, s22_magasin_*" \
	bash -c '! grep -E "^[a-z0-9_]+\(\) \{$" "$1" | grep -vE "^(pose_s22_magasin|controle_s22_magasin|s22_magasin_[a-z_]+)\(\) \{$"' _ "$F"
attendu oui "fins de ligne LF" bash -c '! grep -q $'"'"'\r'"'"' "$1"' _ "$F"

# shellcheck source=../../../devices/samsung-beyond1lte/couche.d/40-s22-magasin.sh
. "$F"
fausse_racine() {	# les binaires et fichiers des paquets de l'essai
	local r=$1
	mkdir -p "$r/usr/bin" "$r/usr/share/xdg-desktop-portal/portals"
	for b in flatpak bwrap fusermount3 dbus-update-activation-environment; do
		printf '#!/bin/sh\n' > "$r/usr/bin/$b"; chmod 755 "$r/usr/bin/$b"
	done
	: > "$r/usr/share/xdg-desktop-portal/portals/gtk.portal"
}

R=$T/bonne; fausse_racine "$R"
attendu non "avant la pose : contrôle refusé" controle_s22_magasin "$R"
attendu oui "pose" pose_s22_magasin
attendu oui "après la pose : contrôle accepté" controle_s22_magasin "$R"
attendu oui "fichier du dépôt posé tel quel" cmp "$DEVROOT/applis/magasin/image/flathub.flatpakrepo" "$R/usr/share/ztos/magasin/flathub.flatpakrepo"
attendu oui "filtre posé tel quel" cmp "$DEVROOT/applis/magasin/image/flathub.filtre" "$R/usr/share/ztos/magasin/flathub.filtre"
attendu oui "portails : fichier au nom de la session (XDG_CURRENT_DESKTOP=ztMETRO)" test -f "$R/usr/share/xdg-desktop-portal/ztmetro-portals.conf"

piege() {	# piege DESCRIPTION COMMANDE_SUR_LA_COPIE
	local d=$1 c=$T/piege-$ok-$ko; shift
	cp -a "$R" "$c"
	(cd "$c" && eval "$*")
	attendu non "piège : $d" controle_s22_magasin "$c"
}
piege "flatpak absent" 'rm usr/bin/flatpak'
piege "fusermount3 absent (fuse3)" 'rm usr/bin/fusermount3'
piege "portail GTK absent" 'rm usr/share/xdg-desktop-portal/portals/gtk.portal'
piege "dbus-update-activation-environment absent" 'rm usr/bin/dbus-update-activation-environment'
piege "filtre sans « deny * » en tête" 'sed -i "/^deny \*$/d" usr/share/ztos/magasin/flathub.filtre'
piege "filtre qui ouvre tout" 'echo "allow *" >> usr/share/ztos/magasin/flathub.filtre'
piege "filtre avec une ligne inconnue" 'echo "allow app/x; rm -rf /" >> usr/share/ztos/magasin/flathub.filtre'
piege "filtre remplacé par un lien" 'mv usr/share/ztos/magasin/flathub.filtre f && ln -s /f usr/share/ztos/magasin/flathub.filtre'
piege "portails sans défaut gtk" 'sed -i "s/^default=gtk$/default=wlr/" usr/share/xdg-desktop-portal/ztmetro-portals.conf'
piege "fichier du dépôt sans clé" 'sed -i "/^GPGKey=/d" usr/share/ztos/magasin/flathub.flatpakrepo'
piege "fichier du dépôt en http" 'sed -i "s|^Url=https:|Url=http:|" usr/share/ztos/magasin/flathub.flatpakrepo'
piege "fichier du dépôt absent" 'rm usr/share/ztos/magasin/flathub.flatpakrepo'
piege "un dépôt posé pour le système" 'mkdir -p etc/flatpak/remotes.d && : > etc/flatpak/remotes.d/flathub.flatpakrepo'

# le filtre lui-même : refuse tout d'abord, n'ouvre que des références nommées
G=$DEVROOT/applis/magasin/image/flathub.filtre
attendu oui "filtre : première règle « deny * »" bash -c '[ "$(grep -v "^#" "$1" | grep -v "^$" | head -n 1)" = "deny *" ]' _ "$G"
attendu oui "filtre : aucune appli ouverte par un joker" bash -c '! grep -E "^allow app/" "$1" | grep -q "\*"' _ "$G"
P=$DEVROOT/devices/samsung-beyond1lte/paquets.d/s22-flatpak.txt
attendu oui "paquets du Store : noms valides pour paquets.d" \
	bash -c '! grep -vE "^(#.*|[a-z0-9@_+][a-z0-9@._+-]*)$" "$1"' _ "$P"
for p in flatpak xdg-desktop-portal xdg-desktop-portal-gtk; do
	attendu oui "paquets du Store : $p" grep -qx "$p" "$P"
done

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
