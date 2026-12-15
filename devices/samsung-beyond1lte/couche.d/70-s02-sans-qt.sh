# Fragment de la couche, ztOS 0.6 (shell 2, lot 8, 2026-12-14) : l'image ne
# contient ni Angelfish, ni PySide6, ni Qt, et xdg-utils y est, demandé par
# son nom (xdg-open, appelé par le shell, ne tenait qu'à qt6-base). Le retrait
# lui-même est dans packages.txt (posé par le shell 1, 48e0554), avec un contrôle
# juste après pacman dans build-b1lte-image.sh ; ce fragment ne pose rien, il
# relit l'image FINIE et la forme B (système en lecture seule), où le contrôle
# de construction ne passe plus
# (et refuse aussi Qt 5, PySide et Shiboken). Lu dans la base de pacman, à sa place
# d'avant ou d'après la forme B (/usr/lib/ztos/pacman). Essai :
# scripts/test-s02-sans-qt.sh.

pose_s02_sans_qt() {
	:	# rien à poser : packages.txt fait le retrait
}

# s02_sans_qt_base RACINE : le dossier « local » de la base de pacman
s02_sans_qt_base() {
	local b
	for b in "$1/var/lib/pacman/local" "$1/usr/lib/ztos/pacman/local"; do
		[ -d "$b" ] && [ ! -L "$b" ] && { echo "$b"; return 0; }
	done
	return 1
}

# s02_sans_qt_paquets BASE : « nom raison » par paquet installé (raison 0 :
# demandé par son nom ; 1 : tiré par une dépendance)
s02_sans_qt_paquets() {
	local d
	for d in "$1"/*/desc; do
		[ -f "$d" ] || continue
		awk 'p == "NAME" { n = $0 } p == "REASON" { r = $0 } { p = "" }
			/^%NAME%$/ { p = "NAME" } /^%REASON%$/ { p = "REASON" }
			END { if (n != "") print n, (r == "" ? 0 : r) }' "$d"
	done
}

# s02_sans_qt_interdit NOM : vrai pour Angelfish, PySide, Shiboken et Qt
s02_sans_qt_interdit() {
	case $1 in
	angelfish | pyside2 | pyside6 | shiboken2 | shiboken6 | python-pyside* | python-shiboken* | qt | qt5 | qt6 | qt5-* | qt6-*) return 0 ;;
	esac
	return 1
}

# controle_s02_sans_qt RACINE
controle_s02_sans_qt() {
	local r=$1 b liste nom raison
	b=$(s02_sans_qt_base "$r") || return 1
	liste=$(s02_sans_qt_paquets "$b")
	[ -n "$liste" ] || return 1
	while read -r nom raison; do
		! s02_sans_qt_interdit "$nom" || return 1
	done <<<"$liste"
	# xdg-utils : installé, demandé par son nom, et son programme là
	grep -qx 'xdg-utils 0' <<<"$liste" || return 1
	[ -e "$r/usr/bin/xdg-open" ] || return 1
	# rien de Qt ni d'Angelfish resté hors de pacman
	[ ! -e "$r/usr/bin/angelfish" ] && [ ! -e "$r/usr/share/applications/org.kde.angelfish.desktop" ] || return 1
	! compgen -G "$r/usr/lib/libQt[56]Core.so*" >/dev/null || return 1
	! compgen -G "$r/usr/lib/python3*/site-packages/PySide[26]" >/dev/null || return 1
}
