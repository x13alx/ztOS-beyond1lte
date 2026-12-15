#!/bin/bash
# visuels-vitrine : dessine les écrans de ztOS pour la page d'accueil de la
# vitrine, SANS téléphone et sans root. Écrit pour ztOS beyond1lte, 2026-12-14
# (0.6, shell 2 ; docs/etudes/etude-06-bancs-outils.md, 9.3). Refait en vague 2
# avec les applis de la 0.6 (applis/).
#
#   scripts/visuels-vitrine.sh            compile et dessine
#   scripts/visuels-vitrine.sh --liste    la liste des écrans, rien d'autre
#   scripts/visuels-vitrine.sh --a-vide   tout sauf la compilation et le dessin :
#                                         arbre, correctifs, gardes (rapide)
#
# Deux sources d'écrans :
#  - les applis de la 0.6 (applis/ : Téléphone, Messages, Contacts, Horloge,
#    Musique, Galerie ; Fichiers attend que son --render attende la lecture
#    du dossier : demandé au shell 22), compilées sur le banc natif x86-64 du shell 3
#    (scripts/banc-natif.sh), dessinées par leur « --render » dans un dossier
#    personnel JETABLE rempli de données inventées : la base de téléphonie
#    d'exemple de Messages (« ztmessages --exemples » : personnes, messages et
#    appels inventés, numéros des tranches de fiction de l'ARCEP), des images
#    abstraites faites par ffmpeg (dégradés), des documents aux noms inventés ;
#    Horloge et Musique ont leurs propres exemples ;
#  - le shell (verrouillage, accueil, notifications), qui ne se compile pas en
#    natif (wlroots 0.20) : dans la racine arm64 des essais (ROOTFS, lecture
#    seule, qemu), comme scripts/test-ztmetro-patches.sh. SHELL_ECRANS=0 le saute.
# Les images sont réduites à LARGEUR pixels, rangées dans OUT avec VISUELS.txt
# (source, commande, empreinte et taille). Rien n'est copié dans vitrine/.
#
# GARDES (publier-vitrine.sh ne contrôle que le texte, pas les images) :
#   G1. Aucune capture du téléphone : toutes les images viennent du dessin fait
#       ici, sur des données fabriquées ici. Le script ne sait pas importer une image.
#   G2. Aucune donnée personnelle : le dossier personnel des rendus est neuf
#       (mktemp), jamais le vrai ; ce qu'il contient est relu contre le prénom du
#       mainteneur et la liste INTERDITS (un mot par ligne, hors dépôt) : un mot
#       trouvé arrête tout. Les textes d'exemple du code qui contiennent un de ces
#       mots sont listés dans VISUELS.txt, à relire.
#   G3. Le fond d'écran (shell) : aucun par défaut. FOND=fichier demande
#       FOND_LICENCE="titre, auteur, source, licence" ; Microsoft et Nokia refusés.
#   G4. OUT est hors de vitrine/ et hors des fichiers suivis par Git.
#   G5. Chaque image fait au plus 2 Mio.
#
# Variables : BX (omonullos-beyondx, défaut ~/src/omonullos-beyondx), ROOTFS
# (défaut ~/src/b1-image/root), OUT (défaut releves/visuels-vitrine), LANGUE (en,
# en-GB, fr, de ; défaut en : la page d'accueil de la vitrine est en anglais ;
# le texte des gens reste en français), LARGEUR (720), FOND, FOND_LICENCE,
# INTERDITS (défaut releves/vitrine-interdits.txt), DUREE_MAX (1800 s),
# SHELL_ECRANS (1), TOUT=1 (garde aussi les rendus bruts du shell, jamais publiés).
#
# Durée : applis natives, une minute environ (compilation du cœur et des applis
# la première fois) ; shell en arm64, deux minutes. À annoncer avant de lancer
# (règle 13), jamais pendant qu'une image se construit.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
OUT=${OUT:-$SRC/releves/visuels-vitrine}
LANGUE=${LANGUE:-en}
LARGEUR=${LARGEUR:-720}
FOND=${FOND:-}
FOND_LICENCE=${FOND_LICENCE:-}
INTERDITS=${INTERDITS:-$SRC/releves/vitrine-interdits.txt}
DUREE_MAX=${DUREE_MAX:-1800}
SHELL_ECRANS=${SHELL_ECRANS:-1}
TOUT=${TOUT:-0}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
OSREL=$SRC/devices/samsung-beyond1lte/overlay/etc/os-release
W=360 H=760	# le S10 à l'échelle 4 : 1440 x 3040 pixels
PRENOM='x13alx'	# le même que scripts/publier-vitrine.sh

die() { echo "visuels-vitrine : $*" >&2; exit 1; }

# Les écrans : fichier | origine | argument | ce que c'est.
#   shell : un PNG écrit par « ztmetro --render » (racine arm64 ; vitrine-* :
#           correctif 0201, avec les notifications inventées de NOTES), ou par
#           « ztsettings --render theme » (settings-theme, même racine) ;
#   appli : « PROGRAMME PAGE [DOSSIER] » d'une appli de applis/ (banc natif) ;
#           @DOCS : le dossier Documents fabriqué.
ECRANS=(
	"01-verrouillage|shell|vitrine-lock|écran de verrouillage (heure, date, notifications inventées)"
	"02-accueil|shell|start-full|accueil (les tuiles des applis de la 0.6, en entier)"
	"03-notifications|shell|vitrine-shade|centre de notifications (cartes inventées) et actions rapides"
	"03b-parametres|shell|settings-theme|Paramètres, le thème (aucun état de matériel)"
	"04-telephone|appli|ztphone journal|Téléphone, le journal des appels"
	"05-clavier|appli|ztphone clavier|Téléphone, le clavier"
	"06-appel-entrant|appli|ztphone entrant|Téléphone, un appel entrant"
	"07-messages|appli|ztmessages fils|Messages, les conversations"
	"08-conversation|appli|ztmessages fil|Messages, une conversation"
	"09-contacts|appli|ztcontacts liste|Contacts, la liste"
	"10-fiche|appli|ztcontacts fiche|Contacts, une fiche"
	"11-horloge|appli|zthorloge alarmes|Horloge, les alarmes"
	"12-monde|appli|zthorloge monde|Horloge, l'heure dans le monde"
	"13-musique|appli|ztmusique albums|Musique, les albums"
	"14-lecteur|appli|ztmusique lecteur|Musique, le lecteur"
	"16-galerie|appli|ztgalerie 0|Galerie, les photos par date"
	"17-albums|appli|ztgalerie 1|Galerie, les albums"
	"18-fichiers|appli|ztfiles 2 @DOCS|Fichiers, un dossier"
	"19-onglets|appli|ztnavigateur onglets|Navigateur, les onglets"
	"20-favoris|appli|ztnavigateur favoris|Navigateur, les favoris"
)
# (le Store n'a pas d'exemple dans son rendu : il lui faut un dépôt Flatpak
# d'essai, que seul son test fabrique ; demandé au shell 3. Pas d'écran.)

MODE=dessin
case ${1:-} in
"") ;;
--liste) MODE=liste ;;
--a-vide) MODE=a-vide ;;
*) die "option inconnue : $1 (--liste ou --a-vide)" ;;
esac
[ $# -le 1 ] || die "une seule option à la fois"
if [ "$MODE" = liste ]; then
	for e in "${ECRANS[@]}"; do IFS='|' read -r n o a d <<<"$e"; printf '%-22s %-6s %-26s %s\n' "$n.png" "$o" "$a" "$d"; done
	exit 0
fi

# ---------- contrôles d'entrée et gardes G3, G4 ----------
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
case $LANGUE in en|en-GB|fr|de) ;; *) die "LANGUE « $LANGUE » : en, en-GB, fr ou de" ;; esac
case $LARGEUR in ''|*[!0-9]*) die "LARGEUR « $LARGEUR » : un nombre de pixels" ;; esac
[ "$LARGEUR" -ge 240 ] && [ "$LARGEUR" -le 1440 ] || die "LARGEUR $LARGEUR : entre 240 et 1440"
OUT=$(realpath -m -- "$OUT")	# jugé AVANT d'être créé
case $OUT/ in
"$SRC"/releves/*) ;;
"$SRC"/*) die "G4 : OUT ($OUT) est dans le dépôt, hors de releves/ : les images ne vont dans vitrine/ qu'après relecture, à la main" ;;
esac
mkdir -p "$OUT"
if [ -n "$FOND" ]; then
	[ -s "$FOND" ] || die "G3 : FOND « $FOND » absent ou vide"
	FOND=$(cd "$(dirname "$FOND")" && pwd)/$(basename "$FOND")
	if grep -qiE 'lumia|nokia|microsoft|windows|bing|msft' <<<"$FOND"; then
		die "G3 : « $FOND » : jamais un fond de Microsoft ou de Nokia dans la vitrine"
	fi
	[ -n "$FOND_LICENCE" ] || die "G3 : FOND demande FOND_LICENCE=\"titre, auteur, source, licence\""
else
	[ -z "$FOND_LICENCE" ] || die "G3 : FOND_LICENCE sans FOND"
fi
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
P=("$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch)
[ -e "${P[0]}" ] || die "aucun correctif dans $PATCHES"
[ -s "$OSREL" ] || die "pas d'os-release dans la couche"
for e in "${ECRANS[@]}"; do
	IFS='|' read -r _ o a _ <<<"$e"
	[ "$o" = appli ] || continue
	p=${a%% *}
	grep -rqx "NOM := $p" "$SRC"/applis/*/appli.mk || die "aucune appli de applis/ ne s'appelle $p"
done
# shellcheck source=version.sh
. "$SRC/scripts/version.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-visuels.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
mkdir -p "$T/png"

# ---------- 1. le dossier personnel des rendus, tout inventé (G1, G2) ----------
M=$T/maison
# une seule langue par jeu d'images : les documents inventés dans la langue du jeu
if [ "${LANGUE%%-*}" = fr ]; then
	D1=Factures D2=Recettes D3=Vacances
	F1="Gâteau de la grand-mère.txt" F2="À emporter.txt" F3="Électricité janvier.txt" F4="Compte rendu.txt"
	export ZT_EXEMPLES=fr
else
	D1=Bills D2=Recipes D3=Holidays
	F1="Grandma's cake.txt" F2="To pack.txt" F3="Electricity January.txt" F4="Meeting notes.txt"
	export ZT_EXEMPLES=en	# les exemples anglais de Messages (applis/messages/exemples.c)
fi
mkdir -p "$M/.config/ztmetro" "$M/Documents/$D1" "$M/Documents/$D2" "$M/Documents/$D3" \
	"$M/Pictures/Bretagne" "$M/Pictures/Montagne" "$M/Downloads" "$M/Music"
printf 'language = %s\nscale = 4\n' "$LANGUE" > "$M/.config/ztmetro/config"
printf 'Farine, beurre, sucre, œufs.\n' > "$M/Documents/$D2/$F1"
printf 'Liste : crème solaire, chapeau, cartes.\n' > "$M/Documents/$D3/$F2"
printf 'Facture inventée, aucun montant réel.\n' > "$M/Documents/$D1/$F3"
printf 'Notes de réunion (exemple).\n' > "$M/Documents/$F4"
# shell : beyondx et la configuration de l'image
git -C "$BX" show $BX_COMMIT:os/overlay/etc/skel/.config/ztmetro/config > "$T/config-skel"
cat "$T/config-skel" "$M/.config/ztmetro/config" > "$T/config-shell"

# G2 : les mots interdits, dans tout ce qui vient d'être fabriqué
MOTS=("$PRENOM")
if [ -s "$INTERDITS" ]; then
	while IFS= read -r m; do [ -n "$m" ] && MOTS+=("$m"); done < <(grep -vE '^\s*(#|$)' "$INTERDITS")
fi
controle_mots() {	# controle_mots DOSSIER… : arrêt si un mot interdit y est
	local m r
	for m in "${MOTS[@]}"; do
		r=$(grep -rnIwF -- "$m" "$@" 2>/dev/null | head -n 5 || true)
		[ -z "$r" ] || { echo "$r" | cut -c1-160 >&2; die "G2 : un mot interdit est dans les données des rendus"; }
		r=$(find "$@" -iname "*$m*" 2>/dev/null | head -n 3)
		[ -z "$r" ] || { echo "$r" >&2; die "G2 : un mot interdit est dans un nom de fichier des rendus"; }
	done
}
controle_mots "$M" "$T/config-shell"
# les textes d'exemple du code dessiné (applis et shell) : listés, à relire
: > "$T/a-relire.txt"
for m in "${MOTS[@]}"; do
	grep -rnwF --include='*.c' -- "$m" "$SRC/applis" 2>/dev/null | grep -E '"[^"]*'"$m"'[^"]*"' | sed "s|^$SRC/||" | cut -c1-160 >> "$T/a-relire.txt" || true
done
echo "gardes : ${#MOTS[@]} mot(s) interdit(s) cherché(s) ; données fabriquées propres ; $(wc -l < "$T/a-relire.txt") texte(s) du code à relire"

if [ "$MODE" = a-vide ]; then
	echo "à vide : ni compilation ni dessin. ${#ECRANS[@]} écrans prévus, vers $OUT, langue $LANGUE, largeur $LARGEUR px, fond : ${FOND:-aucun}, shell : $SHELL_ECRANS"
	echo "VISUELS_A_VIDE_OK"
	exit 0
fi
command -v ffmpeg >/dev/null || die "ffmpeg manque (images abstraites de la Galerie)"
DEBUT=$(date +%s)

# ---------- 2. les applis, sur le banc natif ----------
echo "applis : compilation sur le banc natif…"
cd "$SRC/applis"
SC=$(ls commun/*.c commun/*/*.c | grep -v -e '^commun/tests/' -e '^commun/test/' | tr '\n' ' ')
timeout "$DUREE_MAX" bash "$SRC/scripts/banc-natif.sh" applis SRC_COMMUN="$SC" all > "$T/applis.log" 2>&1 ||
	{ tail -n 20 "$T/applis.log"; die "applis : la compilation a échoué"; }
cd "$SRC"
# le dossier de construction de CE worktree et de CE jeu de correctifs, nommé
# comme le fait scripts/banc-natif.sh (construit()) : jamais celui d'un autre shell
ARBRE=$(bash "$SRC/scripts/banc-natif.sh" arbre | tail -n 1)
B="${BANC_NATIF:-$HOME/banc-natif}/construit/$(echo "$SRC" | sha256sum | cut -c1-8)-${ARBRE##*/}/bin"
for p in ztphone ztmessages ztcontacts zthorloge ztmusique ztgalerie ztfiles ztnavigateur ztstore; do
	[ -x "$B/$p" ] || die "$p pas compilé ($B)"
done
eval "$(bash "$SRC/scripts/banc-natif.sh" env)"
# la base de téléphonie d'exemple, là où les applis la cherchent
"$B/ztmessages" --exemples "$M/.local/share/ztos" > /dev/null || die "base d'exemple : refus"
# des images abstraites (dégradés de ffmpeg), sans personne ni lieu
for i in 1 2 3 4 5 6; do
	d=$([ $i -le 3 ] && echo Bretagne || echo Montagne)
	ffmpeg -loglevel error -f lavfi -i "gradients=s=1600x1200:c0=0x$(printf '%06x' $((i * 2654435 % 16777215))):c1=0x1a2a6c:seed=$i" \
		-frames:v 1 -y "$M/Pictures/$d/IMG_2026120$i.jpg" || die "ffmpeg : image $i"
	touch -d "2026-12-0$i 1$i:00" "$M/Pictures/$d/IMG_2026120$i.jpg"
done
controle_mots "$M"
rendre_appli() {	# rendre_appli NOM PROGRAMME PAGE [DOSSIER]
	local dossier=${4:-}
	[ "$dossier" != @DOCS ] || dossier=$M/Documents
	env -i PATH="$PATH" LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}" HOME="$M" LANG=C.UTF-8 TZ=Europe/Paris ZT_EXEMPLES="$ZT_EXEMPLES" \
		XDG_RUNTIME_DIR="$T/run" ZT_CELL_STATUS="$T/etat-modem" ZT_CELL_CTL="$T/tube" \
		ZMC_RENDER_WIDTH=$W ZT_RENDER_HEIGHT=$((H - 76)) timeout 60 "$B/$2" --render "$3" "$T/png/$1.png" \
		${dossier:+"$dossier"} > "$T/png-$1.log" 2>&1 || true
}
mkdir -p "$T/run"
OPERATEUR=$([ "${LANGUE%%-*}" = fr ] && echo Opérateur || echo Carrier)	# (un nom inventé, d'aucun réseau)
printf 'modem=online\nsim=ready\noperator=%s\nbars=4\nregistered=1\ntech=4G\ncall=incoming\ncall_number=0639981201\n' "$OPERATEUR" > "$T/etat-modem"
for e in "${ECRANS[@]}"; do
	IFS='|' read -r n o a _ <<<"$e"
	# shellcheck disable=SC2086  # (PROGRAMME PAGE [DOSSIER] : des mots, voulus séparés)
	[ "$o" = appli ] && rendre_appli "$n" $a
done

# ---------- 3. le shell, dans la racine arm64 ----------
if [ "$SHELL_ECRANS" = 1 ]; then
	[ -x "$ROOTFS/usr/bin/gcc" ] && [ -x "$ROOTFS/usr/bin/make" ] || die "pas de gcc ni de make dans $ROOTFS (SHELL_ECRANS=0 pour s'en passer)"
	[ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "pas de binfmt qemu-aarch64"
	Z=$T/src
	mkdir -p "$Z" "$T/fake" "$T/home/.config/ztmetro" "$T/hw/run/zbatt" "$T/shell"
	git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$Z" --strip-components=1
	rm -rf --one-file-system "${Z:?}/ref"
	# 0503 : Paramètres parle à bluetoothd par zbt (applis/commun/bt.c, bt.h),
	# posé dans l'arbre comme le font build-b1lte-image.sh et test-ztmetro-patches.sh
	mkdir -p "$Z/zbt" && cp "$SRC/applis/commun/bt.c" "$SRC/applis/commun/bt.h" "$Z/zbt/" || die "zbt absent (applis/commun/bt.c)"
	# 0416 : le pavé du PIN (zc-pin-dessin.c, zc-pin.h), de même
	mkdir -p "$Z/zc" && cp "$SRC/applis/commun/zc-pin-dessin.c" "$SRC/applis/commun/zc-pin.h" "$Z/zc/" ||
		die "zc-pin-dessin.c absent (applis/commun)"
	for p in "${P[@]}"; do
		patch -d "$Z" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" || die "${p##*/} ne s'applique pas (--fuzz=0)"
	done
	printf '%s\0' "Samsung Galaxy S10 (SM-G973F)" > "$T/fake/model"
	ztos_balises "7.3.7$ZTOS_KSUFFIX #1" < "$OSREL" > "$T/fake/os-release"
	cp "$T/fake/os-release" "$T/fake/lib-os-release"
	cp "$SRC/devices/samsung-beyond1lte/overlay/etc/ztoscoresensorframework/components" "$T/components"
	cp "$T/config-shell" "$T/home/.config/ztmetro/config"
	printf '80\n' > "$T/hw/run/zbatt/capacity"; printf 'Discharging\n' > "$T/hw/run/zbatt/status"; printf '3950000\n' > "$T/hw/run/zbatt/voltage_now"
	[ -z "$FOND" ] || cp "$FOND" "$T/fond"
	# l'accueil d'un téléphone garni : les applis de la 0.6, tailles variées ;
	# icônes dessinées par le shell (l'Horloge, sans icône à elle dans la racine
	# de dessin, a son initiale)
	if [ "${LANGUE%%-*}" = fr ]; then
		set -- Téléphone Messages Contacts Musique Horloge Fichiers Store Paramètres Photos Navigateur Terminal
	else
		set -- Phone Messages People Music Clock Files Store Settings Photos Browser Terminal
	fi
	{
		echo "# accueil des images de la vitrine (scripts/visuels-vitrine.sh)"
		echo "medium | accent | $1 | phone | ztphone"
		echo "medium | accent | $2 | message | ztmessages"
		echo "wide | accent | $3 | people | ztcontacts"
		echo "medium | accent | $4 | music | ztmusique"
		# (« @zthorloge.svg » : la clé que ztapps donne à une icône par chemin ;
		# sur le téléphone, par son nom dans le thème : « @zthorloge »)
		echo "small | accent | $5 | @zthorloge.svg | zthorloge"
		echo "small | accent | $6 | folder | ztfiles"
		echo "small | accent | $7 | store | ztstore"
		echo "small | accent | $8 | gear | ztsettings"
		echo "wide | accent | $9 | photo | ztgalerie"
		echo "medium | accent | ${10} | globe | ztnavigateur"
		echo "medium | accent | ${11} | terminal | foot"
	} > "$T/home/.config/ztmetro/tiles"
	set --
	# des notifications inventées (personnes des exemples, aucun prénom réel) ;
	# l'état du réseau d'exemple, le même que pour les applis
	# (pas de notification du Téléphone : sa marque est mal dessinée dans la
	# rangée du verrouillage, défaut signalé au shell 4)
	# (pas « Wi-Fi connecté » : la tuile Wi-Fi du rendu est éteinte)
	if [ "${LANGUE%%-*}" = fr ]; then
		printf '%s\n' "Messages|Léa Moreau|Tu passes à la boulangerie en rentrant ?" \
			"Messages|Antoine Girard|On se retrouve devant la gare à 18 h." \
			"Messages|0639985566|Je te rappelle ce soir." > "$T/notes"
	else
		printf '%s\n' "Messages|Léa Moreau|Could you stop by the bakery on your way home?" \
			"Messages|Antoine Girard|Meet you in front of the station at 6." \
			"Messages|0639985566|I'll call you back tonight." > "$T/notes"
	fi
	# l'icône de l'Horloge sur sa tuile : son entrée et son icône (applis/horloge),
	# mises en cache par ztapps lui-même, comme sur le téléphone
	mkdir -p "$T/home/.local/share/applications" "$T/home/icones"
	cp "$SRC/applis/horloge/zthorloge.svg" "$T/home/icones/"
	sed 's|^Icon=.*|Icon=/tmp/zt/home/icones/zthorloge.svg|' "$SRC/applis/horloge/zthorloge.desktop" \
		> "$T/home/.local/share/applications/zthorloge.desktop"
	# ztapps ne garde que les applis dont le programme est là : un zthorloge
	# vide (jamais lancé : un rendu ne lance rien), le temps du rendu
	mkdir -p "$T/bin"
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/zthorloge"
	chmod 755 "$T/bin/zthorloge"
	cp "$T/etat-modem" "$T/etat-modem-shell"
	sed -i '/^call/d' "$T/etat-modem-shell"	# (pas d'appel en cours sur l'accueil)
	printf 'data=1\ndata_on=1\n' >> "$T/etat-modem-shell"
	controle_mots "$T/home" "$T/notes"
	{
		echo "W=$W H=$H FOND=$([ -n "$FOND" ] && echo /tmp/zt/fond)"
		cat <<'INNER'
set -eu
cd /tmp/zt/src
D='-DZT_DT_MODEL=\"/tmp/zt/fake/model\" -DZT_OS_RELEASE=\"/tmp/zt/fake/os-release\" -DZT_OS_RELEASE_LIB=\"/tmp/zt/fake/lib-os-release\" -DZT_HW_ROOT=\"/tmp/zt/hw\" -DZT_COMPONENTS=\"/tmp/zt/components\"'
make -s -j"$(nproc)" --output-sync=target CFLAGS="-O2 $D" ztmetro settings/ztsettings apps/ztapps > /tmp/zt/build.log 2>&1 || { tail -n 30 /tmp/zt/build.log; exit 1; }
export HOME=/tmp/zt/home XDG_RUNTIME_DIR=/tmp/zt/run LANG=C.UTF-8
export ZT_CELL_STATUS=/tmp/zt/etat-modem-shell ZTMETRO_RENDER_NOTES=/tmp/zt/notes TZ=Europe/Paris
export PATH="$PATH:/tmp/zt/bin"
mkdir -p "$XDG_RUNTIME_DIR"
./apps/ztapps --once > /tmp/zt/ztapps.log 2>&1 || true	# le cache des applis et de leurs icônes
mkdir -p /tmp/zt/shell
{ cat /tmp/zt/ztapps.log; ls -lR "$HOME/.cache/ztmetro"; } > /tmp/zt/shell/ztapps.txt 2>&1 || true
if [ -n "$FOND" ]; then
	ZTMETRO_WALL=$FOND ZTMETRO_RENDER_SIZE=${W}x$H ./ztmetro --render /tmp/zt/shell > /tmp/zt/shell.log 2>&1 || true
else
	ZTMETRO_RENDER_SIZE=${W}x$H ./ztmetro --render /tmp/zt/shell > /tmp/zt/shell.log 2>&1 || true
fi
ZMC_RENDER_WIDTH=$W ZT_RENDER_HEIGHT=$((H - 76)) ./settings/ztsettings --render theme /tmp/zt/shell/settings-theme.png > /tmp/zt/settings.log 2>&1 || true
INNER
	} > "$T/inner.sh"
	echo "shell : compilation et dessin dans $ROOTFS (au plus $DUREE_MAX s)…"
	timeout "$DUREE_MAX" unshare -r -m --propagation private bash -s "$ROOTFS" "$T" <<'NS' || die "shell : compilation ou dessin en échec ou trop long"
set -eu
R=$1 T=$2
mount --bind "$R" "$R"
mount -o remount,bind,ro "$R"
mount -t tmpfs tmpfs "$R/tmp"
mkdir "$R/tmp/zt"
mount --bind "$T" "$R/tmp/zt"
mount --rbind /dev "$R/dev"
mount --rbind /proc "$R/proc"
chroot "$R" /usr/bin/env -i PATH=/usr/bin:/usr/local/bin /bin/sh /tmp/zt/inner.sh
NS
	for e in "${ECRANS[@]}"; do
		IFS='|' read -r n o a _ <<<"$e"
		[ "$o" = shell ] && cp "$T/shell/$a.png" "$T/png/$n.png" 2>/dev/null || true
	done
fi
echo "dessin fait en $(( $(date +%s) - DEBUT )) s"

# ---------- 4. réduction, contrôles des images (G1, G5), sortie ----------
manque=0
for e in "${ECRANS[@]}"; do
	IFS='|' read -r n o _ d <<<"$e"
	[ "$o" = shell ] && [ "$SHELL_ECRANS" != 1 ] && continue
	f=$T/png/$n.png
	if [ ! -s "$f" ]; then echo "  MANQUE : $n.png ($d) ; journal : $(tail -n 2 "$T/png-$n.log" 2>/dev/null | tr '\n' ' ')" >&2; manque=1; continue; fi
	ffmpeg -loglevel error -i "$f" -vf "scale='min($LARGEUR,iw)':-2:flags=lanczos" -y "$T/png/$n.r.png" && mv "$T/png/$n.r.png" "$f"
	[ "$(head -c 8 "$f" | od -An -tx1 | tr -d ' \n')" = 89504e470d0a1a0a ] || die "$n.png n'est pas un PNG"
	[ "$(stat -c %s "$f")" -le 2097152 ] || die "G5 : $n.png fait $(stat -c %s "$f") octets, plus de 2 Mio (baisser LARGEUR)"
done
[ "$manque" = 0 ] || die "des écrans n'ont pas été dessinés (voir ci-dessus)"
find "$OUT" -maxdepth 1 -type f \( -name '*.png' -o -name VISUELS.txt \) -delete
rm -rf --one-file-system "${OUT:?}/tout-le-shell"
if [ "$TOUT" = 1 ] && [ "$SHELL_ECRANS" = 1 ]; then
	mkdir -p "$OUT/tout-le-shell"
	cp "$T"/shell/*.png "$OUT/tout-le-shell/"
	cp "$T"/shell/*.txt "$OUT/tout-le-shell/" 2>/dev/null || true	# (la trace de ztapps)
	echo "NE PAS PUBLIER : rendus bruts du shell, pour choisir. shade-notes porte le prénom." > "$OUT/tout-le-shell/NE-PAS-PUBLIER.txt"
fi
{
	echo "Visuels de ztOS pour la vitrine, dessinés sans téléphone par scripts/visuels-vitrine.sh"
	echo "date : $(date '+%F %T') ; ztOS $ZTOS_VERSION ; applis de applis/ (banc natif) et shell beyondx $BX_COMMIT avec ${#P[@]} correctifs"
	echo "langue : $LANGUE ; écran : ${W} x $H points, réduit à $LARGEUR px de large ; texte des gens en français"
	echo "fond d'écran : $([ -n "$FOND" ] && echo "$(basename "$FOND") ; $FOND_LICENCE" || echo 'aucun (fond uni du shell)')"
	echo "données : personnes, messages et appels inventés (numéros des tranches de fiction de l'ARCEP), images abstraites (ffmpeg), documents inventés ; aucune capture du téléphone"
	echo
	for e in "${ECRANS[@]}"; do
		IFS='|' read -r n o a d <<<"$e"
		[ -s "$T/png/$n.png" ] || continue
		cp "$T/png/$n.png" "$OUT/$n.png"
		echo "$n.png | $d | $o : $a | $(stat -c %s "$OUT/$n.png") octets | sha256 $(sha256sum < "$OUT/$n.png" | cut -d' ' -f1)"
	done
	echo
	echo "Textes d'exemple du code qui contiennent un mot interdit (à relire sur les images) : $(wc -l < "$T/a-relire.txt")"
	cat "$T/a-relire.txt"
} > "$OUT/VISUELS.txt"
cat "$OUT/VISUELS.txt"
echo "VISUELS_OK : $(ls "$OUT"/*.png | wc -l) images dans $OUT"
echo "À faire à la main, après relecture des images par x13alx : les copier dans vitrine/docs/visuels/ et les citer dans vitrine/README.md."
