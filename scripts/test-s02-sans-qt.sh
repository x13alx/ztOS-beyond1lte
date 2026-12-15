#!/bin/bash
# test-s02-sans-qt.sh : le fragment de contrôle du shell 2
# (devices/samsung-beyond1lte/couche.d/70-s02-sans-qt.sh) dans les deux sens :
# des racines bonnes acceptées (avant et après la forme B), chaque manière de
# laisser revenir Qt, PySide ou Angelfish refusée, xdg-utils absent ou
# seulement tiré par une dépendance refusé ; puis, si elle est sur le poste,
# la vraie racine de la 0.5.3.3 (qui a Qt) refusée, et la même avec sa base
# de pacman débarrassée de Qt acceptée. Sans root, sans réseau.
# Écrit pour ztOS beyond1lte, 2026-12-14.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
F=$SRC/devices/samsung-beyond1lte/couche.d/70-s02-sans-qt.sh
REELLE=${REELLE:-$HOME/src/b1-image-formeb/root}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
verifie() { if eval "$2"; then ok=$((ok + 1)); echo "OK $1"; else ko=$((ko + 1)); echo "KO $1"; fi; }
# shellcheck disable=SC1091
. "$SRC/scripts/fragments-b1lte.sh"
verifie "le fragment passe la vérification des fragments de la couche" 'fragments_couche_verifier "$F" 2>/dev/null'
verifie "le lot s'appelle s02_sans_qt" '[ "$(fragments_couche_nom "$F")" = s02_sans_qt ]'
# shellcheck disable=SC1090
. "$F"
verifie "la lecture du fichier ne fait rien (seulement des fonctions)" 'declare -F controle_s02_sans_qt >/dev/null && declare -F pose_s02_sans_qt >/dev/null'

# paquet RACINE BASE NOM RAISON : une fiche dans la base de pacman
paquet() {
	mkdir -p "$1/$2/$3-1.0-1"
	{ printf '%%NAME%%\n%s\n\n%%VERSION%%\n1.0-1\n\n' "$3"; [ "$4" = 0 ] || printf '%%REASON%%\n%s\n\n' "$4"; } > "$1/$2/$3-1.0-1/desc"
}
# racine NOM [forme-b] : une racine conforme
racine() {
	local r=$T/$1 b=var/lib/pacman/local
	[ "${2:-}" = forme-b ] && b=usr/lib/ztos/pacman/local
	mkdir -p "$r/usr/bin" "$r/usr/lib" "$r/usr/share/applications"
	printf '#!/bin/sh\n' > "$r/usr/bin/xdg-open"
	paquet "$r" "$b" bash 0
	paquet "$r" "$b" python 0
	paquet "$r" "$b" xdg-utils 0
	paquet "$r" "$b" sqlite 0
	paquet "$r" "$b" glib2 1
	echo "$r"
}
r=$(racine bonne); verifie "racine conforme : acceptée" 'controle_s02_sans_qt "$r"'
r=$(racine formeb forme-b); verifie "racine conforme en forme B (base dans /usr/lib/ztos/pacman) : acceptée" 'controle_s02_sans_qt "$r"'
for p in angelfish pyside6 shiboken6 qt6-base qt6-webengine qt6-svg qt6-wayland qt6-declarative qt5-base python-pyside6; do
	for raison in 0 1; do
		r=$(racine "p-$p-$raison"); paquet "$r" var/lib/pacman/local "$p" "$raison"
		verifie "$p installé ($( [ $raison = 0 ] && echo 'par son nom' || echo 'par une dépendance')) : refusé" '! controle_s02_sans_qt "$r"'
	done
done
r=$(racine qtsvg-formeb forme-b); paquet "$r" usr/lib/ztos/pacman/local qt6-svg 1
verifie "qt6-svg en forme B : refusé" '! controle_s02_sans_qt "$r"'
r=$(racine xdg-dep); rm -rf "${r:?}/var/lib/pacman/local/xdg-utils-1.0-1"; paquet "$r" var/lib/pacman/local xdg-utils 1
verifie "xdg-utils seulement tiré par une dépendance : refusé" '! controle_s02_sans_qt "$r"'
r=$(racine xdg-absent); rm -rf "${r:?}/var/lib/pacman/local/xdg-utils-1.0-1"
verifie "xdg-utils absent : refusé" '! controle_s02_sans_qt "$r"'
r=$(racine xdg-open); rm -f "$r/usr/bin/xdg-open"
verifie "xdg-open manquant : refusé" '! controle_s02_sans_qt "$r"'
r=$(racine prog); printf '#!/bin/sh\n' > "$r/usr/bin/angelfish"
verifie "programme angelfish resté hors de pacman : refusé" '! controle_s02_sans_qt "$r"'
r=$(racine entree); : > "$r/usr/share/applications/org.kde.angelfish.desktop"
verifie "entrée org.kde.angelfish.desktop restée : refusée" '! controle_s02_sans_qt "$r"'
r=$(racine lib); : > "$r/usr/lib/libQt6Core.so.6"
verifie "libQt6Core restée hors de pacman : refusée" '! controle_s02_sans_qt "$r"'
r=$(racine pyside); mkdir -p "$r/usr/lib/python3.13/site-packages/PySide6"
verifie "PySide6 resté dans les modules Python : refusé" '! controle_s02_sans_qt "$r"'
r=$(racine sans-base); rm -rf "${r:?}/var/lib/pacman"
verifie "pas de base de pacman : refusé (rien n'est accepté sans preuve)" '! controle_s02_sans_qt "$r"'
r=$(racine vide); rm -rf "${r:?}"/var/lib/pacman/local/*
verifie "base de pacman vide : refusée" '! controle_s02_sans_qt "$r"'
r=$(racine lien); mv "$r/var/lib/pacman/local" "$r/var/lib/pacman/vrai"; ln -s vrai "$r/var/lib/pacman/local"
verifie "base de pacman remplacée par un lien : refusée" '! controle_s02_sans_qt "$r"'
r=$(racine noms); paquet "$r" var/lib/pacman/local qtcreator-docs 1; paquet "$r" var/lib/pacman/local libqtxdg 1
verifie "des noms qui commencent par qt sans être Qt 5 ou 6 : acceptés" 'controle_s02_sans_qt "$r"'

# la vraie racine d'essai du poste, si elle est là (lecture seule). Elle était
# celle de la 0.5.3.3 (Angelfish et Qt installés) ; depuis la 0.6.0, elle est
# sans Qt : le contrôle est jugé sur ce qu'elle contient vraiment (suite du
# shell 1 du 14 décembre au soir : l'ancienne attente « refusée » tombait).
B=$(s02_sans_qt_base "$REELLE" 2>/dev/null)
if [ -n "$B" ]; then
	avec_qt=0
	for d in "$B"/*/; do
		n=$(sed -n '/^%NAME%$/{n;p;q}' "$d/desc" 2>/dev/null)
		s02_sans_qt_interdit "$n" && { avec_qt=1; break; }
	done
	if [ "$avec_qt" = 1 ]; then
		verifie "vraie racine d'essai avec Qt ou Angelfish (0.5.3.3) : refusée" '! controle_s02_sans_qt "$REELLE"'
	else
		verifie "vraie racine d'essai sans Qt ni Angelfish (0.6) : acceptée" 'controle_s02_sans_qt "$REELLE"'
	fi
	# sa base de pacman copiée, débarrassée de ce que le fragment de paquets retire
	# et de ce qui partait avec (fermeture mesurée au lot 2), xdg-utils demandé par son nom
	c=$T/reelle; mkdir -p "$c/var/lib/pacman/local" "$c/usr/bin"; printf '#!/bin/sh\n' > "$c/usr/bin/xdg-open"
	for d in "$B"/*/; do
		n=$(sed -n '/^%NAME%$/{n;p;q}' "$d/desc")
		s02_sans_qt_interdit "$n" && continue
		cp -r "$d" "$c/var/lib/pacman/local/"
	done
	x=$(ls -d "$c"/var/lib/pacman/local/xdg-utils-* 2>/dev/null | head -n 1)
	[ -n "$x" ] && sed -i '/^%REASON%$/,+2d' "$x/desc"
	verifie "la même base sans Qt ni Angelfish, xdg-utils demandé par son nom : acceptée" 'controle_s02_sans_qt "$c"'
	echo "  (base réelle : $(ls "$B" | wc -l) paquets ; sans Qt : $(ls "$c/var/lib/pacman/local" | wc -l))"
else
	echo "  (pas de racine de la 0.5.3.3 sur ce poste : $REELLE ; essai réel sauté)"
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
