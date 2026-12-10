#!/bin/bash
# test-media-b1lte : les fonds et sonneries de ztOS dans l'image (version
# corrective de la 0.5, décision de x13alx du 2026-12-06), essayés À VIDE : sans
# root, sans construire d'image, sans téléphone, sans rien télécharger. Tout
# se passe dans un dossier temporaire, effacé à la fin.
#   1. controle_media sur un faux paquet de 23 morceaux et un faux
#      ztos-media-fetch : accepté, puis refusé (morceau modifié, manquant,
#      fichier en trop, 22 lignes, COMMIT illisible, parts/ en lien) ;
#   2. pose_media sur une fausse racine : un fichier déjà là est gardé, rien
#      hors des deux dossiers, marque, modes, DTMF ; refus si
#      backgrounds/ztos est un lien, ou si un DTMF manque au paquet ;
#   3. retire_ouzbekistan : photo, vignette et ligne de crédits retirées, le
#      reste gardé ; refus si la série n'y est plus ;
#   4. le vrai cache (~/src/ztos-media/b3bff47), s'il est là, avec NOTRE
#      ztos-media-fetch ; sinon sauté ;
#   5. build-b1lte-image.sh : --media obligatoire, ordre des appels, ligne de
#      /etc/ztos-build, image privée écrite.
# Les fonctions sont extraites TELLES QUELLES de build-b1lte-image.sh (entre
# ses marques >>> media et <<< media ; pas_lien, sa ligne).
# Écrit pour ztOS beyond1lte, 2026-12-06.
#
#   bash scripts/test-media-b1lte.sh
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
B=$SRC/scripts/build-b1lte-image.sh
FETCH=$SRC/devices/samsung-beyond1lte/overlay/usr/local/libexec/ztos-media-fetch
CACHE=${ZTOS_MEDIA:-$HOME/src/ztos-media/b3bff47}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@" >"$T/sortie" 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d (accepté : $r)"; ok=$((ok + 1))
	else echo "KO  $d (accepté : $r, attendu $a)"; sed 's/^/    /' "$T/sortie"; ko=$((ko + 1)); fi
}
vrai() {	# vrai DESCRIPTION COMMANDE… : la commande doit réussir
	local d=$1; shift
	if "$@" >"$T/sortie" 2>&1; then echo "OK  $d"; ok=$((ok + 1))
	else echo "KO  $d"; sed 's/^/    /' "$T/sortie"; ko=$((ko + 1)); fi
}

sed -n '/^# >>> media$/,/^# <<< media$/p' "$B" > "$T/media.sh"
grep -q '^pose_media()' "$T/media.sh" && grep -q '^controle_media()' "$T/media.sh" && grep -q '^retire_ouzbekistan()' "$T/media.sh" ||
	{ echo "KO  marques >>> media / <<< media introuvables dans $B"; exit 1; }
grep '^pas_lien() ' "$B" >> "$T/media.sh"
# shellcheck source=/dev/null
. "$T/media.sh"
COMMIT_FAUX=0123456789abcdef0123456789abcdef01234567

# fauxpaquet NOM [sans-dtmfpd] : $T/NOM/parts (23 morceaux) et $T/NOM.fetch
fauxpaquet() {
	local n=$1 s=$T/src-$1 k
	mkdir -p "$s/usr/local/share/backgrounds/ztos/Lumia 1020" "$s/usr/local/share/backgrounds/ztos/.thumbs/Lumia 1020" \
		"$s/usr/local/share/sounds/ztos/phone" "$s/usr/local/share/sounds/ztos/system" "$s/etc"
	for k in 0 1 2 3 4 5 6 7 8 9 ast pd; do
		head -c 4000 /dev/urandom > "$s/usr/local/share/sounds/ztos/phone/dtmf$k.wav"
	done
	[ "${2:-}" != sans-dtmfpd ] || rm "$s/usr/local/share/sounds/ztos/phone/dtmfpd.wav"
	echo nouveau > "$s/usr/local/share/sounds/ztos/system/pip.wav"
	echo photo > "$s/usr/local/share/backgrounds/ztos/Lumia 1020/01.jpg"
	echo vignette > "$s/usr/local/share/backgrounds/ztos/.thumbs/Lumia 1020/01.jpg.jpg"
	echo intrus > "$s/etc/intrus"
	(cd "$s" && tar --owner=0 --group=0 -cJf "$T/$n.tar.xz" usr etc)
	mkdir -p "$T/$n/parts"
	split -n 23 "$T/$n.tar.xz" "$T/$n/parts/ztos-media.tar.xz.part"
	{
		echo "COMMIT=$COMMIT_FAUX"
		echo 'done <<SUMS'
		(cd "$T/$n/parts" && sha256sum ztos-media.tar.xz.part* | sed 's/  / /')
		echo SUMS
	} > "$T/$n.fetch"
}
# fausseracine NOM : l'état de l'image avant la pose (default de beyondx,
# un son à nous qui porte le nom d'un son du paquet)
fausseracine() {
	local r=$T/$1 b=$T/$1/usr/local/share/backgrounds/ztos
	mkdir -p "$b/Oʻzbekiston" "$b/.thumbs/Oʻzbekiston" "$b/Togʻlar" "$b/.thumbs/Togʻlar" "$r/usr/local/share/sounds/ztos/system"
	echo khiva > "$b/Oʻzbekiston/01.jpg"; echo k > "$b/.thumbs/Oʻzbekiston/01.jpg.jpg"
	echo montagne > "$b/Togʻlar/02.jpg"; echo m > "$b/.thumbs/Togʻlar/02.jpg.jpg"
	printf 'Oʻzbekiston/01.jpg\tFile:Jiva, Itchan Kala 08.jpg\tCC BY-SA 4.0\thttps://x\nTogʻlar/02.jpg\tFile:Serra.jpg\tCC BY-SA 4.0\thttps://y\n' > "$b/.credits.tsv"
	echo ancien > "$r/usr/local/share/sounds/ztos/system/pip.wav"
}

# ---------------------------------------------------------------- 1. controle_media
echo "== 1. controle_media (faux paquet de 23 morceaux)"
fauxpaquet m
attendu oui "faux paquet, faux ztos-media-fetch" controle_media "$T/m" "$T/m.fetch"
vrai "MEDIA_COMMIT lu dans FETCH" bash -c '. "$1"; controle_media "$2" "$3" && [ "$MEDIA_COMMIT" = "$4" ]' _ "$T/media.sh" "$T/m" "$T/m.fetch" "$COMMIT_FAUX"
copie() { rm -rf "${T:?}/$1"; cp -r "$T/m" "$T/$1"; }
copie m1; printf x >> "$T/m1/parts/ztos-media.tar.xz.partak"
attendu non "un morceau modifié d'un octet" controle_media "$T/m1" "$T/m.fetch"
copie m2; rm "$T/m2/parts/ztos-media.tar.xz.partaw"
attendu non "un morceau manquant" controle_media "$T/m2" "$T/m.fetch"
copie m3; touch "$T/m3/parts/x"
attendu non "un fichier en trop dans parts/" controle_media "$T/m3" "$T/m.fetch"
sed '/partaw$/d' "$T/m.fetch" > "$T/f22"
attendu non "FETCH à 22 lignes" controle_media "$T/m" "$T/f22"
sed 's/^COMMIT=.*/COMMIT=b3bff47/' "$T/m.fetch" > "$T/fcommit"
attendu non "COMMIT illisible (pas 40 chiffres)" controle_media "$T/m" "$T/fcommit"
mkdir -p "$T/m4"; ln -s "$T/m/parts" "$T/m4/parts"
attendu non "parts/ est un lien" controle_media "$T/m4" "$T/m.fetch"

# ---------------------------------------------------------------- 2. pose_media
echo "== 2. pose_media (fausse racine)"
controle_media "$T/m" "$T/m.fetch" || exit 1
fausseracine r
attendu oui "pose sur la fausse racine" pose_media "$T/m" "$T/r"
S=$T/r/usr/local/share
vrai "notre pip.wav gardé (--skip-old-files)" grep -qx ancien "$S/sounds/ztos/system/pip.wav"
vrai "les 12 DTMF posés" bash -c '[ "$(ls "$1" | grep -c "^dtmf.*\.wav$")" = 12 ]' _ "$S/sounds/ztos/phone"
vrai "photo et vignette du paquet posées (nom avec espace)" test -f "$S/backgrounds/ztos/Lumia 1020/01.jpg" -a -f "$S/backgrounds/ztos/.thumbs/Lumia 1020/01.jpg.jpg"
vrai "rien hors des deux dossiers (etc/intrus absent)" test ! -e "$T/r/etc"
vrai "marque .ztos-media : le commit, 0644" bash -c '[ "$(cat "$1")" = "$2" ] && [ "$(stat -c %a "$1")" = 644 ]' _ "$S/backgrounds/ztos/.ztos-media" "$COMMIT_FAUX"
vrai "fichiers lisibles et dossiers traversables par tous" bash -c '[ -z "$(find "$1" \( -type f ! -perm -444 \) -o \( -type d ! -perm -555 \))" ]' _ "$S"
fausseracine r2; mkdir -p "$T/ailleurs"
rm -rf "${T:?}/r2/usr/local/share/backgrounds/ztos"; ln -s "$T/ailleurs" "$T/r2/usr/local/share/backgrounds/ztos"
attendu non "backgrounds/ztos est un lien" pose_media "$T/m" "$T/r2"
vrai "rien écrit à travers le lien" bash -c '[ -z "$(ls -A "$1")" ]' _ "$T/ailleurs"
fauxpaquet sd sans-dtmfpd
controle_media "$T/sd" "$T/sd.fetch" || exit 1
fausseracine r3
attendu non "paquet sans phone/dtmfpd.wav" pose_media "$T/sd" "$T/r3"
vrai "pas de marque après un refus" test ! -e "$T/r3/usr/local/share/backgrounds/ztos/.ztos-media"

# ---------------------------------------------------------------- 3. retire_ouzbekistan
echo "== 3. retire_ouzbekistan"
fausseracine o
BG=$T/o/usr/local/share/backgrounds/ztos
attendu oui "retrait sur la série par défaut de beyondx" retire_ouzbekistan "$T/o"
vrai "aucun nom contenant zbek" bash -c '[ -z "$(find "$1" -iname "*zbek*")" ]' _ "$BG"
vrai "crédits : seule la ligne Togʻlar reste" bash -c '[ "$(cut -f1 "$1")" = "Togʻlar/02.jpg" ]' _ "$BG/.credits.tsv"
vrai "Togʻlar/02.jpg et sa vignette gardés" test -f "$BG/Togʻlar/02.jpg" -a -f "$BG/.thumbs/Togʻlar/02.jpg.jpg"
attendu non "série déjà absente (beyondx a changé)" retire_ouzbekistan "$T/o"

# ---------------------------------------------------------------- 4. vrai cache
echo "== 4. le vrai cache ($CACHE)"
attendu oui "NOTRE ztos-media-fetch : commit b3bff47 et 23 empreintes lisibles" bash -c '
	. "$1"; MEDIA_COMMIT=$(sed -n "s/^COMMIT=\([0-9a-f]\{40\}\)$/\1/p" "$2")
	[ "$MEDIA_COMMIT" = b3bff4734727cea7e6d9c5092abdce415516daf2 ] &&
	[ "$(sed -n "/^done <<SUMS$/,/^SUMS$/p" "$2" | sed "1d;\$d" | grep -cE "^[0-9a-f]{64} ztos-media\.tar\.xz\.part[a-z]{2}$")" = 23 ]' _ "$T/media.sh" "$FETCH"
if [ -d "$CACHE/parts" ]; then
	attendu oui "vrai cache, 23 morceaux contre NOTRE ztos-media-fetch" controle_media "$CACHE" "$FETCH"
else
	echo "--  vrai cache absent : sauté (ZTOS_MEDIA=DOSSIER pour un autre emplacement)"
fi

# ---------------------------------------------------------------- 5. build-b1lte-image.sh
echo "== 5. build-b1lte-image.sh (texte)"
vrai "--media lu par realpath -e, et obligatoire" bash -c 'grep -qF -- "--media) MEDIA=\$(realpath -e \"\$2\"); shift 2 ;;" "$1" && grep -q "^\[ -n \"\$MEDIA\" \] || die \"--media DOSSIER obligatoire" "$1"' _ "$B"
vrai "--media refusé dans le dépôt" grep -q '^case $MEDIA in "$SRC"|"$SRC"/\*) die' "$B"
vrai "controle_media avant busybox, contre NOTRE ztos-media-fetch" bash -c '
	a=$(grep -n "^controle_media \"\$MEDIA\" \"\$DEVSRC/overlay/usr/local/libexec/ztos-media-fetch\" || die" "$1" | cut -d: -f1)
	b=$(grep -n "^# --- busybox, Arch Linux ARM ---" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$B"
vrai "retire_ouzbekistan juste après la copie de default, sans condition" bash -c '
	a=$(grep -n "^cp -a --no-preserve=ownership \"\$BX/os/wallpapers/default/.\"" "$1" | cut -d: -f1)
	b=$(grep -n "^retire_ouzbekistan \"\$R\" || die" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$b" -gt "$a" ] && [ "$b" -le $((a + 2)) ]' _ "$B"
vrai "pose_media après layer.sh, avant les réglages" bash -c '
	a=$(grep -n "^\. \"\$DEVSRC/layer.sh\"" "$1" | cut -d: -f1)
	b=$(grep -n "^pose_media \"\$MEDIA\" \"\$R\" || die" "$1" | cut -d: -f1)
	c=$(grep -n "^# --- réglages ---" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]' _ "$B"
vrai "/etc/ztos-build : ligne media" grep -qF 'echo "media ztos-media $MEDIA_COMMIT (23 morceaux)"' "$B"
vrai "image privée écrite à côté de l'option" bash -c 'sed -n "2,45p" "$1" | grep -q "RESTE PRIVÉE ET N.EST JAMAIS PUBLIÉE"' _ "$B"
vrai "procedure-05.md : --media dans la commande de construction" \
	grep -q 'build-b1lte-image.sh --modules .* --media ~/src/ztos-media/b3bff47 ' "$SRC/docs/procedures/anciennes/procedure-05.md"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
