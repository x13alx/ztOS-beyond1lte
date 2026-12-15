# Fragment de la couche, ztOS 0.6 (shell 22, 2026-12-14) : ce que le Store
# (applis/magasin, Flatpak par utilisateur) demande à l'image. Installé dans
# l'image depuis la suite 4 du shell 22 (décision de x13alx, 2026-12-14, après les
# planches : Fichiers et le Store sur le téléphone). Paquets :
# devices/samsung-beyond1lte/paquets.d/s22-flatpak.txt. Le binaire ztstore
# vient de applis/ (INSTALLER := oui), il remplace celui de l'amont.
# Rien n'est activé, rien n'est lancé : trois fichiers de données. Le dépôt
# Flathub n'est PAS ajouté ici : un dépôt par utilisateur vit dans le dossier
# personnel (données) ; le Store l'ajoute au premier lancement depuis
# flathub.flatpakrepo (fichier public de Flathub, sa clé GPG dedans : rien
# n'est téléchargé pour l'ajouter, et la vérification reste en service).
# Essai : bash applis/magasin/tests/test-image.sh

s22_magasin_source() {
	printf '%s\n' "$DEVROOT/applis/magasin/image"
}

pose_s22_magasin() {
	local s
	s=$(s22_magasin_source)
	[ -f "$s/flathub.filtre" ] && [ -f "$s/flathub.flatpakrepo" ] && [ -f "$s/ztmetro-portals.conf" ] ||
		die "magasin : fichiers absents de $s"
	install -Dm644 "$s/flathub.filtre" "$R/usr/share/ztos/magasin/flathub.filtre"
	install -Dm644 "$s/flathub.flatpakrepo" "$R/usr/share/ztos/magasin/flathub.flatpakrepo"
	install -Dm644 "$s/ztmetro-portals.conf" "$R/usr/share/xdg-desktop-portal/ztmetro-portals.conf"
}

# controle_s22_magasin RACINE : Flatpak et ses pièces présents ; le filtre refuse
# tout d'abord ; le portail de la session est nommé ; aucun dépôt posé pour
# le système (tout est par utilisateur) ; rien de l'ancienne voie root.
controle_s22_magasin() {
	local r=$1 f=$1/usr/share/ztos/magasin/flathub.filtre p=$1/usr/share/xdg-desktop-portal/ztmetro-portals.conf
	[ -x "$r/usr/bin/flatpak" ] && [ -x "$r/usr/bin/bwrap" ] || return 1
	[ -x "$r/usr/bin/fusermount3" ] || return 1
	[ -x "$r/usr/bin/dbus-update-activation-environment" ] || return 1
	[ -f "$r/usr/share/xdg-desktop-portal/portals/gtk.portal" ] || return 1
	[ -f "$f" ] && [ ! -L "$f" ] && [ -f "$p" ] && [ ! -L "$p" ] || return 1
	# la première règle qui n'est pas un commentaire refuse tout
	[ "$(grep -v '^#' "$f" | grep -v '^$' | head -n 1)" = 'deny *' ] || return 1
	! grep -v '^#' "$f" | grep -v '^$' | grep -qvE '^(deny \*|allow (app|runtime)/[A-Za-z0-9._*-]+)$' || return 1
	grep -qx 'default=gtk' "$p" || return 1
	# le fichier du dépôt : Flathub en https, avec sa clé
	local d=$r/usr/share/ztos/magasin/flathub.flatpakrepo
	[ -f "$d" ] && [ ! -L "$d" ] || return 1
	[ "$(head -n 1 "$d")" = '[Flatpak Repo]' ] || return 1
	grep -qx 'Url=https://dl.flathub.org/repo/' "$d" || return 1
	grep -qE '^GPGKey=[A-Za-z0-9+/=]{100,}$' "$d" || return 1
	# aucun dépôt du système : rien dans /etc/flatpak/remotes.d
	[ -z "$(ls -A "$r/etc/flatpak/remotes.d" 2>/dev/null)" ] || return 1
}
