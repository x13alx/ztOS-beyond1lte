#!/bin/bash
# Test à vide de nos ztos-media-fetch et zcommons-fetch (surcouche,
# devices/samsung-beyond1lte/overlay/usr/local/libexec) en forme B : rien ne
# s'écrit dans /usr ; ce qui est téléchargé va dans /var/local/share (les
# données) ; ce que l'image a déjà n'est ni retéléchargé ni recopié.
# Écrit pour ztOS beyond1lte, 2026-12-12 (branche 052-formeb). Tourne dans WSL,
# sans root et sans réseau.
#
#   bash scripts/test-telechargements-formeb.sh
#
# Copie de chaque script où /usr/local/share, /var/local/share, /var/tmp,
# /run et /usr/local/lib/omonullos/wallpapers sont redirigés sous un dossier
# temporaire. ztos-media-fetch : curl est un bouchon qui sert un faux jeu en
# 23 morceaux, dont les empreintes remplacent celles du script (le reste du
# script est inchangé). zcommons-fetch : un faux commons-fetch.py tient le
# même contrat que celui de beyondx (« un fichier déjà là est gardé », relu
# ici dans la vraie copie de beyondx) ; « import PIL » est accepté par un
# bouchon de python3.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
L=$D/devices/samsung-beyond1lte/overlay/usr/local/libexec
BX=${BX:-$HOME/src/omonullos-beyondx}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
KO=0
ok() { echo "OK  $*"; }
ko() { echo "KO  $*"; KO=$((KO + 1)); }
PY=$(command -v python3) || { echo "python3 absent"; exit 2; }

echo "--- le texte des deux scripts"
for f in ztos-media-fetch zcommons-fetch; do
	c=$(grep -v '^[[:space:]]*#' "$L/$f")
	grep -qE -- '-C /( |$)|> */usr/|chmod -R [^|]*/usr/|"/usr/local/share" 16|/usr/local/share 16' <<<"$c" &&
		ko "$f : écrit encore dans /usr" || ok "$f : aucune écriture vers /usr dans le texte"
	grep -q '/var/local/share' <<<"$c" && ok "$f : téléchargements dans /var/local/share" || ko "$f : pas de /var/local/share"
done
# ce que build-b1lte-image.sh (controle_media) lit dans ztos-media-fetch
grep -qx 'COMMIT=b3bff4734727cea7e6d9c5092abdce415516daf2' "$L/ztos-media-fetch" &&
	[ "$(sed -n '/^done <<SUMS$/,/^SUMS$/p' "$L/ztos-media-fetch" | sed '1d;$d' | grep -cE '^[0-9a-f]{64} ztos-media\.tar\.xz\.part[a-z]{2}$')" = 23 ] &&
	ok "ztos-media-fetch : commit et 23 empreintes lisibles par controle_media" || ko "ztos-media-fetch : commit ou empreintes illisibles"
if [ -f "$BX/os/wallpapers/commons-fetch.py" ]; then
	grep -q 'if os.path.exists(os.path.join(dst, name)):' "$BX/os/wallpapers/commons-fetch.py" &&
		ok "commons-fetch.py de beyondx : un fichier déjà là est gardé (contrat relu)" || ko "commons-fetch.py : contrat changé, relire"
else
	echo "NOTE : $BX absent, contrat de commons-fetch.py non relu"
fi

redirige() {	# redirige SCRIPT SORTIE : les seules variables de chemin, /var/tmp et /run
	sed -e "s|^SYS=/usr/local/share|SYS=$T/sys|" -e "s|^DL=/var/local/share|DL=$T/dl|" \
		-e "s|^DL_SHARE=/var/local/share|DL_SHARE=$T/dl|" -e "s|^LIB=/usr/local/lib/omonullos/wallpapers|LIB=$T/lib|" \
		-e "s|/var/tmp|$T/tmp|g" -e "s|/run/|$T/run/|g" "$1" > "$2"
	chmod 755 "$2"
	if grep -v '^[[:space:]]*#' "$2" | grep -qE '(^|[^a-zA-Z0-9_.])/(usr|var|opt|etc)/'; then
		ko "${1##*/} : un chemin du système reste hors des variables : $(grep -v '^[[:space:]]*#' "$2" | grep -E '(^|[^a-zA-Z0-9_.])/(usr|var|opt|etc)/' | head -n 2)"
	else ok "${1##*/} : tous ses chemins passent par SYS, DL, LIB, /var/tmp et /run"; fi
}
arbre() { (cd "$1" 2>/dev/null && find . \( -type f -o -type l \) -print0 | LC_ALL=C sort -z | xargs -0r sha256sum); }
mkdir -p "$T/bin" "$T/run/user"
# python3 : « import PIL » accepté, le reste au vrai python3
cat > "$T/bin/python3" <<EOF
#!/bin/sh
[ "\$1 \$2" = "-c import PIL" ] && exit 0
exec $PY "\$@"
EOF
chmod 755 "$T/bin/python3"

echo "--- ztos-media-fetch"
# faux jeu : une série que l'image a déjà (avec une photo de plus), une
# nouvelle, des sonneries ; découpé en 23 morceaux
J=$T/jeu/usr/local/share
mkdir -p "$J/backgrounds/ztos/Lumia/" "$J/backgrounds/ztos/.thumbs/Lumia" "$J/backgrounds/ztos/Nokia" "$J/sounds/ztos/phone"
echo jeu-01 > "$J/backgrounds/ztos/Lumia/01.jpg"; echo jeu-02 > "$J/backgrounds/ztos/Lumia/02.jpg"
echo pouce-02 > "$J/backgrounds/ztos/.thumbs/Lumia/02.jpg.jpg"
echo jeu-n1 > "$J/backgrounds/ztos/Nokia/01.jpg"; echo ring > "$J/sounds/ztos/phone/Ring01.wav"
echo dtmf > "$J/sounds/ztos/phone/dtmf1.wav"
head -c 300000 /dev/urandom > "$J/sounds/ztos/phone/Ring02.wav"
mkdir -p "$T/parts"
(cd "$T/jeu" && tar -cJf "$T/jeu.tar.xz" usr)
split -n 23 -a 2 "$T/jeu.tar.xz" "$T/parts/ztos-media.tar.xz.part"
[ "$(ls "$T/parts" | wc -l)" = 23 ] || { echo "découpage en 23 impossible"; exit 2; }
SUMS=$(cd "$T/parts" && sha256sum ztos-media.tar.xz.part* | awk '{ print $1 " " $2 }')
redirige "$L/ztos-media-fetch" "$T/media.sh"
awk -v s="$SUMS" '/^done <<SUMS$/ { print; print s; skip = 1; next } /^SUMS$/ { skip = 0 } !skip' "$T/media.sh" > "$T/media.sh.2" &&
	mv "$T/media.sh.2" "$T/media.sh" && chmod 755 "$T/media.sh"
cat > "$T/bin/curl" <<EOF
#!/bin/sh
# curl … -o SORTIE URL : le morceau du faux jeu
while [ \$# -gt 1 ]; do [ "\$1" = -o ] && o=\$2; shift; done
echo "\$1" >> $T/curl.appels
cp "$T/parts/\${1##*/}" "\$o"
EOF
chmod 755 "$T/bin/curl"
# df : de la place
cat > "$T/bin/df" <<'EOF'
#!/bin/sh
printf 'Filesystem 1024-blocks Used Available Capacity Mounted\nx 999999999 0 999999999 0%% /\n'
EOF
chmod 755 "$T/bin/df"

sys_media() {	# l'image : la série Lumia (01), une sonnerie, sans marque ou avec
	rm -rf "${T:?}/sys" "${T:?}/dl" "${T:?}/tmp"; mkdir -p "$T/sys/backgrounds/ztos/Lumia" "$T/sys/sounds/ztos/phone" "$T/tmp"
	echo image-01 > "$T/sys/backgrounds/ztos/Lumia/01.jpg"; echo image-ring > "$T/sys/sounds/ztos/phone/Ring01.wav"
	[ -z "${1:-}" ] || echo "$1" > "$T/sys/backgrounds/ztos/.ztos-media"
	: > "$T/curl.appels"
}
sys_media b3bff4734727cea7e6d9c5092abdce415516daf2
avant=$(arbre "$T/sys")
OUT=$(PATH=$T/bin:$PATH sh "$T/media.sh" 2>&1); RC=$?
[ "$RC" = 0 ] && [ "$(cat "$T/run/ztos-media.status")" = ok ] && ok "image avec le jeu : « ok »" || ko "image avec le jeu : code $RC : $OUT"
[ ! -s "$T/curl.appels" ] && [ ! -e "$T/dl" ] && ok "image avec le jeu : rien téléchargé, rien écrit" || ko "image avec le jeu : $(cat "$T/curl.appels")"

sys_media
mkdir -p "$T/dl/backgrounds/ztos/Nokia"; echo perso-n1 > "$T/dl/backgrounds/ztos/Nokia/01.jpg"
avant=$(arbre "$T/sys")
OUT=$(PATH=$T/bin:$PATH sh "$T/media.sh" 2>&1); RC=$?
[ "$RC" = 0 ] && [ "$(cat "$T/run/ztos-media.status")" = ok ] && ok "image sans le jeu : téléchargé, « ok »" || ko "image sans le jeu : code $RC : $OUT"
[ "$(grep -c . "$T/curl.appels")" = 23 ] && ok "23 morceaux demandés" || ko "morceaux : $(grep -c . "$T/curl.appels")"
[ "$(arbre "$T/sys")" = "$avant" ] && ok "le système n'a pas changé" || ko "le système a changé"
B=$T/dl/backgrounds/ztos
[ "$(cat "$B/Lumia/02.jpg" 2>/dev/null)" = jeu-02 ] && [ "$(cat "$B/.thumbs/Lumia/02.jpg.jpg" 2>/dev/null)" = pouce-02 ] &&
	ok "photo nouvelle et sa vignette dans les données" || ko "Lumia/02 absente des données"
[ ! -e "$B/Lumia/01.jpg" ] && ok "photo déjà dans l'image : pas recopiée" || ko "Lumia/01 recopiée dans les données"
[ ! -e "$T/dl/sounds/ztos/phone/Ring01.wav" ] && [ -s "$T/dl/sounds/ztos/phone/Ring02.wav" ] && [ -e "$T/dl/sounds/ztos/phone/dtmf1.wav" ] &&
	ok "sonneries : seules celles que l'image n'a pas" || ko "sonneries : $(ls "$T/dl/sounds/ztos/phone" 2>&1)"
[ "$(cat "$B/Nokia/01.jpg")" = perso-n1 ] && ok "un fichier déjà dans les données n'est pas remplacé" || ko "fichier des données remplacé"
[ "$(cat "$B/.ztos-media" 2>/dev/null)" = b3bff4734727cea7e6d9c5092abdce415516daf2 ] && ok "marque dans les données" || ko "marque absente"
[ -z "$(ls -A "$T/tmp")" ] && ok "dossier temporaire retiré" || ko "reste dans /var/tmp : $(ls -A "$T/tmp")"
sys_media; rm -f "$T/parts/ztos-media.tar.xz.partak.bak"; cp "$T/parts/ztos-media.tar.xz.partak" "$T/partak"
echo x >> "$T/parts/ztos-media.tar.xz.partak"
OUT=$(PATH=$T/bin:$PATH sh "$T/media.sh" 2>&1); RC=$?
[ "$RC" = 1 ] && grep -q '^error: wrong file' "$T/run/ztos-media.status" && [ ! -e "$T/dl/backgrounds/ztos/.ztos-media" ] &&
	ok "morceau faux : refus, aucune marque" || ko "morceau faux : code $RC : $(cat "$T/run/ztos-media.status")"
mv "$T/partak" "$T/parts/ztos-media.tar.xz.partak"

echo "--- zcommons-fetch"
mkdir -p "$T/lib"
printf '{"Togʻlar": [], "Dengiz": []}\n' > "$T/lib/commons-picked.json"
# faux commons-fetch.py : même contrat que celui de beyondx (N fichiers par
# série, un fichier déjà là est gardé, vignettes, crédits complétés)
cat > "$T/lib/commons-fetch.py" <<'EOF'
import json, os, sys
cands = json.load(open(sys.argv[1], encoding="utf-8")); out = sys.argv[2]; N = int(sys.argv[3])
root = os.path.join(out, "backgrounds", "ztos")
with open(os.path.join(os.environ["ZTEST"], "py.appels"), "a") as f: f.write(out + "\n")
cred = os.path.join(root, ".credits.tsv")
lines = open(cred, encoding="utf-8").read().splitlines() if os.path.exists(cred) else []
for s in cands:
    os.makedirs(os.path.join(root, s), exist_ok=True); os.makedirs(os.path.join(root, ".thumbs", s), exist_ok=True)
    for i in range(1, N + 1):
        name = "%02d.jpg" % i
        if os.path.exists(os.path.join(root, s, name)): continue
        open(os.path.join(root, s, name), "w").write("commons\n")
        open(os.path.join(root, ".thumbs", s, name + ".jpg"), "w").write("pouce\n")
        lines.append("%s/%s\tFile:x\tCC0\thttps://x" % (s, name))
open(cred, "w", encoding="utf-8").write("\n".join(sorted(set(lines))) + "\n")
EOF
redirige "$L/zcommons-fetch" "$T/commons.sh"
rm -rf "${T:?}/sys" "${T:?}/dl"; mkdir -p "$T/sys/backgrounds/ztos/Togʻlar" "$T/sys/backgrounds/ztos/Lumia"
echo image-t2 > "$T/sys/backgrounds/ztos/Togʻlar/02.jpg"; echo image-l1 > "$T/sys/backgrounds/ztos/Lumia/01.jpg"
printf 'Togʻlar/02.jpg\tFile:image\tCC BY\thttps://image\n' > "$T/sys/backgrounds/ztos/.credits.tsv"
avant=$(arbre "$T/sys")
# un lien laissé par une version précédente, vers une photo que le système n'a plus
mkdir -p "$T/dl/backgrounds/ztos/Dengiz"; ln -s "$T/sys/backgrounds/ztos/Dengiz/05.jpg" "$T/dl/backgrounds/ztos/Dengiz/05.jpg"
OUT=$(ZTEST=$T PATH=$T/bin:$PATH sh "$T/commons.sh" 2>&1); RC=$?
[ "$RC" = 0 ] && [ "$(cat "$T/run/zcommons-walls.status")" = ok ] && ok "téléchargé, « ok »" || ko "code $RC : $OUT"
[ "$(cat "$T/py.appels" 2>/dev/null)" = "$T/dl" ] && ok "commons-fetch.py écrit dans les données" || ko "commons-fetch.py : $(cat "$T/py.appels")"
[ "$(arbre "$T/sys")" = "$avant" ] && ok "le système n'a pas changé" || ko "le système a changé"
C=$T/dl/backgrounds/ztos
[ -L "$C/Togʻlar/02.jpg" ] && [ "$(readlink "$C/Togʻlar/02.jpg")" = "$T/sys/backgrounds/ztos/Togʻlar/02.jpg" ] &&
	ok "photo de l'image : un lien, pas retéléchargée" || ko "Togʻlar/02 : $(ls -l "$C/Togʻlar/02.jpg" 2>&1)"
[ ! -e "$C/.thumbs/Togʻlar/02.jpg.jpg" ] && [ -f "$C/.thumbs/Togʻlar/01.jpg.jpg" ] && ok "vignettes des seules photos téléchargées" || ko "vignettes"
[ "$(find "$C/Togʻlar" -type f | wc -l)" = 15 ] && [ "$(find "$C/Dengiz" -type f | wc -l)" = 16 ] &&
	ok "15 + 16 photos téléchargées" || ko "photos : $(find "$C" -type f | wc -l)"
[ ! -e "$C/Lumia" ] && ok "série hors de la liste : aucun lien" || ko "liens hors liste"
[ -f "$C/Dengiz/05.jpg" ] && [ ! -L "$C/Dengiz/05.jpg" ] && ok "lien vers une photo disparue : retiré, photo retéléchargée" || ko "lien mort gardé"
grep -q "^Togʻlar/02.jpg	File:image" "$C/.credits.tsv" && grep -q '^Dengiz/01.jpg	' "$C/.credits.tsv" &&
	ok "crédits : ceux de l'image, puis les nouveaux" || ko "crédits : $(cat "$C/.credits.tsv")"
[ -s "$C/.commons" ] && ok "marque dans les données" || ko "marque absente"
[ ! -e "$T/run/zcommons-walls.series" ] && ok "fichier de travail retiré" || ko "fichier de travail laissé"
# second passage : rien de nouveau
: > "$T/py.appels"; avant2=$(arbre "$T/dl")
OUT=$(ZTEST=$T PATH=$T/bin:$PATH sh "$T/commons.sh" 2>&1); RC=$?
[ "$RC" = 0 ] && [ "$(arbre "$T/dl" | grep -v '\.commons$\|\.credits\.tsv$')" = "$(grep -v '\.commons$\|\.credits\.tsv$' <<<"$avant2")" ] &&
	ok "second passage : rien de retéléchargé" || ko "second passage : code $RC"

echo
[ "$KO" = 0 ] && echo "TELECHARGEMENTS_FORMEB_OK" || { echo "$KO KO"; exit 1; }
