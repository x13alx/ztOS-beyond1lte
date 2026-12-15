#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 3 : le banc natif x86-64 de WSL.
#
# Sert à compiler et essayer le cœur de ztMETRO (ZrnMetroCore), ses applis et
# le dossier applis/ sur l'hôte WSL, sans la racine arm64 émulée.
#
# Sans root : les paquets de développement d'Ubuntu sont téléchargés par
# « apt-get download » et dépliés par « dpkg -x » dans un dossier du compte
# (par défaut ~/banc-natif). Rien n'est installé dans le système, et le
# dossier se refait à volonté. Ce script ne supprime rien.
#
# Usage, dans WSL, sans root :
#   scripts/banc-natif.sh installer [lecture] [magasin] [pdf]   pose le banc
#       (lecture : libmpv, ffmpeg, playerctl ; magasin : libflatpak ; pdf : poppler-glib)
#   scripts/banc-natif.sh env                   affiche les variables : eval "$(... env)"
#   scripts/banc-natif.sh lancer CMD [ARGS]     lance CMD dans le banc
#   scripts/banc-natif.sh verifier              compile et lance un essai minimal
#   scripts/banc-natif.sh arbre                 prépare l'arbre ztMETRO corrigé (b05e159 + nos
#                                               correctifs du dépôt), affiche son chemin
#   scripts/banc-natif.sh coeur [CIBLES]        make natif dans cet arbre (défaut : cinq applis)
#   scripts/banc-natif.sh applis [CIBLES]       make de applis/ contre cet arbre (défaut : all check) ;
#                                               construit hors du dépôt, dans ~/banc-natif/construit/
#   scripts/banc-natif.sh sorties               affiche le dossier des PNG des tests de applis/
#
# Variables : BANC_NATIF (défaut ~/banc-natif), BX (défaut ~/src/omonullos-beyondx),
# BANC_DEPOT (l'arbre du dépôt dont les correctifs font l'arbre ztMETRO).
# L'arbre est gardé par empreinte des correctifs : il n'est refait (et donc
# recompilé) que si un correctif change (règle 13).
#
# Limite connue : wlroots 0.20 n'est pas dans Ubuntu 26.04 (0.19 seulement).
# Le shell ztmetro.c ne se compile donc pas ici ; il reste dans la racine arm64.
set -euo pipefail

BANC="${BANC_NATIF:-$HOME/banc-natif}"
RACINE="$BANC/racine"
DEBS="$BANC/debs"
ARCHI=x86_64-linux-gnu
BX_COMMIT=b05e159

# Paquets de base : ce que demandent le cœur, les applis de l'amont et applis/.
PAQUETS_BASE="pkgconf pkgconf-bin libcairo2-dev libpango1.0-dev libwayland-dev
libwayland-bin wayland-protocols libegl-dev libgles-dev libxkbcommon-dev
libgdk-pixbuf-2.0-dev libsqlite3-dev librsvg2-dev libpixman-1-dev libdrm-dev
libpulse-dev libjson-c-dev libsndfile1-dev libfontconfig-dev libglib2.0-dev
libsystemd-dev zlib1g-dev"
# Lots à la demande, gros. « lecture » : libmpv (Musique, vidéo de la
# Galerie), les bibliothèques de ffmpeg (étiquettes et pochettes, demande du
# shell 24), playerctl (banc MPRIS). « magasin » : libflatpak (Store, demande
# du shell 22).
PAQUETS_LECTURE="libmpv-dev libavformat-dev libavcodec-dev libavutil-dev libswscale-dev playerctl"
PAQUETS_MAGASIN="libflatpak-dev"
# « pdf » (0.7, lecteur PDF, demande du shell 22) : poppler-glib, et les -dev
# que poppler.pc déclare en Requires.private (pkg-config les exige même pour un
# lien ordinaire ; liste essayée par le shell 22, applis/pdf/tests/banc-pdf.sh
# de 07-s22-pdf).
PAQUETS_PDF="libpoppler-glib-dev libpoppler-dev libpoppler-private-dev libgpgmepp-dev
libopenjp2-7-dev libtiff-dev libnss3-dev libnspr4-dev liblerc-dev libdeflate-dev
libwebp-dev libsharpyuv-dev"

die() { echo "banc-natif : $*" >&2; exit 1; }

[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(uname -m)" = x86_64 ] || die "prévu pour l'hôte x86-64 de WSL"

variables() {
	cat <<EOF
export BANC_NATIF="$BANC"
export PATH="$BANC/bin:$RACINE/usr/bin:\$PATH"
export PKG_CONFIG_PATH="$RACINE/usr/lib/$ARCHI/pkgconfig:$RACINE/usr/share/pkgconfig:$RACINE/usr/lib/pkgconfig"
export CPATH="$RACINE/usr/include:$RACINE/usr/include/$ARCHI\${CPATH:+:\$CPATH}"
export LIBRARY_PATH="$RACINE/usr/lib/$ARCHI\${LIBRARY_PATH:+:\$LIBRARY_PATH}"
export LD_LIBRARY_PATH="$RACINE/usr/lib/$ARCHI:$RACINE/usr/lib/$ARCHI/pulseaudio\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
EOF
}

installer() {
	local paquets="$PAQUETS_BASE" liste n=0 lot
	for lot in "$@"; do
		case $lot in
		lecture) paquets="$paquets $PAQUETS_LECTURE" ;;
		magasin) paquets="$paquets $PAQUETS_MAGASIN" ;;
		pdf) paquets="$paquets $PAQUETS_PDF" ;;
		*) die "lot inconnu : $lot (lecture, magasin, pdf)" ;;
		esac
	done
	mkdir -p "$RACINE" "$DEBS" "$BANC/bin"
	# La simulation d'apt donne la liste complète : paquets demandés, leurs
	# dépendances absentes de l'hôte, et les bibliothèques à monter de version.
	# shellcheck disable=SC2086
	liste=$(apt-get -s install --no-install-recommends $paquets |
		sed -n 's/^Inst \([^ ]*\) .*(\([^ ]*\) .*/\1=\2/p')
	[ -n "$liste" ] || die "apt ne propose rien : paquets déjà installés dans le système ?"
	echo "banc-natif : $(echo "$liste" | wc -l) paquets à déplier dans $RACINE"
	# shellcheck disable=SC2086
	(cd "$DEBS" && apt-get download $liste >/dev/null) ||
		die "téléchargement refusé (listes d'apt périmées ? demander « sudo apt update » à x13alx)"
	for d in "$DEBS"/*.deb; do
		dpkg -x "$d" "$RACINE"
		n=$((n + 1))
	done
	echo "banc-natif : $n paquets dépliés"
	# Un paquet -dev pose libX.so -> libX.so.N ; si libX.so.N est celui de
	# l'hôte (non téléchargé), le lien pend : on le fait pointer vers l'hôte.
	find "$RACINE/usr/lib/$ARCHI" -maxdepth 1 -xtype l | while read -r lien; do
		cible=$(basename "$(readlink "$lien")")
		for dossier in "/usr/lib/$ARCHI" "/lib/$ARCHI"; do
			if [ -e "$dossier/$cible" ]; then
				ln -sfn "$dossier/$cible" "$lien"
				break
			fi
		done
	done
	# pkg-config du banc : les .pc disent prefix=/usr ; --define-prefix le
	# la racine du banc devant chaque chemin rendu (-I, -L, pkgdatadir).
	cat > "$BANC/bin/pkg-config" <<EOF
#!/bin/sh
PKG_CONFIG_SYSROOT_DIR="$RACINE" exec "$RACINE/usr/bin/pkgconf" "\$@"
EOF
	chmod 755 "$BANC/bin/pkg-config"
	variables > "$BANC/env.sh"
	echo "banc-natif : prêt. Variables : $BANC/env.sh"
	local pendants
	pendants=$(find "$RACINE/usr/lib/$ARCHI" -maxdepth 1 -xtype l | wc -l)
	echo "banc-natif : liens de bibliothèque encore pendants : $pendants"
}

pret() { [ -x "$BANC/bin/pkg-config" ] || die "banc absent : lancer « $0 installer »"; }

lancer() {
	pret
	eval "$(variables)"
	exec "$@"
}

verifier() {
	pret
	eval "$(variables)"
	local t
	t=$(mktemp -d)
	cat > "$t/essai.c" <<'EOF'
#include <cairo.h>
#include <pango/pangocairo.h>
#include <sqlite3.h>
#include <wayland-client.h>
#include <xkbcommon/xkbcommon.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <EGL/egl.h>
#include <GLES2/gl2.h>
#include <stdio.h>
int main(void)
{
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 360, 80);
	cairo_t *cr = cairo_create(s);
	PangoLayout *l = pango_cairo_create_layout(cr);
	int w, h;
	cairo_set_source_rgb(cr, 1, 1, 1);
	pango_layout_set_text(l, "banc natif", -1);
	pango_layout_get_pixel_size(l, &w, &h);
	pango_cairo_show_layout(cr, l);
	printf("cairo %s, pango %s, sqlite %s, texte %dx%d\n", cairo_version_string(),
	       pango_version_string(), sqlite3_libversion(), w, h);
	return w > 0 && h > 0 ? 0 : 1;
}
EOF
	# shellcheck disable=SC2046
	cc -std=c11 -Wall -o "$t/essai" "$t/essai.c" \
		$(pkg-config --cflags --libs cairo pangocairo sqlite3 wayland-client wayland-egl egl glesv2 xkbcommon gdk-pixbuf-2.0)
	"$t/essai"
	wayland-scanner --version
	echo "protocoles : $(pkg-config --variable=pkgdatadir wayland-protocols)"
	echo "BANC_NATIF_OK"
}

arbre() {
	local src bx correctifs empreinte z p
	# BANC_DEPOT : un autre arbre du dépôt (une extraction de 06-integration),
	# dont les correctifs font l'arbre ; par défaut, celui de ce script
	src=${BANC_DEPOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
	bx="${BX:-$HOME/src/omonullos-beyondx}"
	correctifs="$src/devices/samsung-beyond1lte/patches/ztmetro"
	[ "$(git -C "$bx" rev-parse --short HEAD 2>/dev/null)" = "$BX_COMMIT" ] ||
		die "$bx n'est pas omonullos-beyondx $BX_COMMIT"
	empreinte=$(cat "$correctifs"/[0-9][0-9][0-9][0-9]-*.patch | sha256sum | cut -c1-12)
	z="$BANC/arbres/$empreinte"
	if [ ! -f "$z/.complet" ]; then
		# Un arbre incomplet : un autre shell le construit (moins de 10 min),
		# ou une construction s'est arrêtée en route. Dans ce cas il est mis de
		# côté sous un autre nom (jamais effacé : au ménage du banc, à la main).
		if [ -e "$z" ]; then
			local age=$(( $(date +%s) - $(stat -c %Y "$z") ))
			[ "$age" -gt 600 ] || die "$z se construit (depuis $age s, sans doute par un autre shell) : réessayer dans un moment"
			mv "$z" "$z.abandonne-$(date +%Y%m%d-%H%M%S)" || die "$z incomplet ne peut pas être mis de côté"
			echo "banc-natif : $z incomplet depuis $age s, mis de côté" >&2
		fi
		# construit à part, mis en place d'un coup quand il est complet : un
		# arrêt en route ne laisse jamais un arbre incomplet sous son nom
		local t
		t=$(mktemp -d "$BANC/arbres/.construction-$empreinte.XXXXXX")
		git -C "$bx" archive "$BX_COMMIT" ztmetro | tar -x -C "$t" --strip-components=1
		for p in "$correctifs"/[0-9][0-9][0-9][0-9]-*.patch; do
			patch -d "$t" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
				die "${p##*/} ne s'applique pas (arbre laissé dans $t)"
		done
		touch "$t/.complet"
		chmod 755 "$t"
		if ! mv -T "$t" "$z" 2>/dev/null; then
			# un autre l'a mis en place entre-temps : le sien sert
			[ -f "$z/.complet" ] || die "$z occupé et incomplet ; le nôtre est dans $t"
			mv "$t" "$t.double"
		fi
	fi
	echo "$z"
}

coeur() {
	pret
	local z
	z=$(arbre)
	eval "$(variables)"
	[ $# -gt 0 ] || set -- settings/ztsettings files/ztfiles phone/ztphone \
		messages/ztmessages contacts/ztcontacts
	make -C "$z" -j"$(nproc)" "$@"
}

# Le dossier de construction de applis/ : hors du dépôt, propre à ce worktree
# et à ce jeu de correctifs (deux shells ne se gênent pas).
construit() {
	local src z
	src=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
	z=$(arbre)
	echo "$BANC/construit/$(echo "$src" | sha256sum | cut -c1-8)-${z##*/}"
}

applis() {
	pret
	local src z o
	src=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
	[ -f "$src/applis/Makefile" ] || die "pas de applis/Makefile dans $src"
	z=$(arbre)
	o=$(construit)
	eval "$(variables)"
	[ $# -gt 0 ] || set -- all check
	make -C "$src/applis" -j"$(nproc)" ZTMETRO="$z" O="$o" "$@"
}

case "${1:-}" in
installer) shift; installer "$@" ;;
env) pret; variables ;;
lancer) shift; [ $# -gt 0 ] || die "lancer : commande manquante"; lancer "$@" ;;
verifier) verifier ;;
arbre) arbre ;;
coeur) shift; coeur "$@" ;;
applis) shift; applis "$@" ;;
sorties) echo "$(construit)/sorties" ;;
*) sed -n '2,30p' "$0"; exit 2 ;;
esac
