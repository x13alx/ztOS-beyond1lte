#!/bin/bash
# w-capteurs.sh : prépare au PC (WSL) le dossier servi par la voie W pour la
# partie capteurs de la séance matérielle (docs/seances/seance-capteurs-05.md, M et W).
#
#   bash scripts/seance/w-capteurs.sh avant
#   bash scripts/seance/w-capteurs.sh essai OUT     (OUT : dossier de sortie de
#                                                   build-boot-b1lte.sh, celui
#                                                   de b1lte-root-05-materiel.img)
#
# Dans ~/essai-http (variable W_HTTP), seuls ces deux dossiers sont refaits à neuf
# (ceux des autres parties de la séance, seance/, bt/, modem/, ne sont pas touchés) :
#   capteurs/      capteurs.sh, lectures-h2a.sh, lectures-k1.sh (blocs extraits
#                  tels quels de procedure-capteurs.md et procedure-camera.md,
#                  comme test-pinctrl-exynos9820.sh et test-camera-k1.sh), et en
#                  mode essai les cinq .ko de OUT/b1lte-root-05-materiel.essai,
#                  vérifiés contre le SHA256SUMS de la construction ; SHA256SUMS
#   hub-correctif/ (mode essai) bcm4775-shub.patch, empreinte et taille du dépôt
# Affiche l'empreinte de capteurs/SHA256SUMS (SUMS_PC), à comparer sur le
# téléphone. Ne lance pas le serveur.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
D=${W_HTTP:-$HOME/essai-http}
NOM=${NOM:-b1lte-root-05-materiel}	# BOOT unique : NOM=b1lte-root-051-essai
NMODS=5; [ "$NOM" != b1lte-root-051-essai ] || NMODS=7	# BOOT unique : zrtc et zrepos en plus
CORRECTIF=${CORRECTIF_HUB:-$HOME/src/capteurs-05/firmware/brcm/bcm4775-shub.patch}
SUMS_HUB=$(sed -n 's/^SUMS_HUB=\([0-9a-f]\{64\}\).*/\1/p' "$SRC/scripts/seance/capteurs.sh")
TAILLE_HUB=$(sed -n 's/^TAILLE_HUB=\([0-9]*\)$/\1/p' "$SRC/scripts/seance/capteurs.sh")
MODS="industrialio.ko kfifo_buf.ko industrialio-triggered-buffer.ko bcm4775-shub.ko s2mpb02-flash-b1lte.ko"

mode=${1:-}
case $mode:$# in
avant:1) ;;
essai:2) OUT=$2; [ -f "$OUT/$NOM.essai/SHA256SUMS" ] || { echo "$OUT/$NOM.essai/SHA256SUMS absent" >&2; exit 1; } ;;
*) echo "usage : w-capteurs.sh avant | essai OUT" >&2; exit 2 ;;
esac

bloc() {	# bloc MARQUE FICHIER : le bloc entre les marques, sans clôtures
	sed -n "/^<!-- $1:debut -->\$/,/^<!-- $1:fin -->\$/p" "$2" | grep -v '^<!--\|^```'
}

rm -rf "${D:?}/capteurs" "${D:?}/hub-correctif"	# seulement nos deux dossiers : seance/, bt/, modem/ restent
mkdir -p "$D/capteurs"
install -m644 "$SRC/scripts/seance/capteurs.sh" "$D/capteurs/capteurs.sh"
bloc h2a-lecture "$SRC/docs/procedures/procedure-capteurs.md" > "$D/capteurs/lectures-h2a.sh"
bloc k1-lecture "$SRC/docs/procedures/procedure-camera.md" > "$D/capteurs/lectures-k1.sh"
for f in lectures-h2a.sh lectures-k1.sh; do
	bash -n "$D/capteurs/$f"
	[ -s "$D/capteurs/$f" ] || { echo "$f vide : marques introuvables" >&2; exit 1; }
done
grep -q '^h2a_lire()' "$D/capteurs/lectures-h2a.sh" && grep -q '^k1_lire()' "$D/capteurs/lectures-k1.sh" ||
	{ echo "h2a_lire ou k1_lire introuvable dans les blocs" >&2; exit 1; }

if [ "$mode" = essai ]; then
	for m in $MODS; do cp "$OUT/$NOM.essai/$m" "$D/capteurs/"; done
	(cd "$D/capteurs" && grep -E "  ($(echo $MODS | tr ' ' '|'))\$" "$OUT/$NOM.essai/SHA256SUMS" | sha256sum -c --quiet) ||
		{ echo "modules autres que ceux de la construction" >&2; exit 1; }
	[ "$(grep -c '\.ko$' "$OUT/$NOM.essai/SHA256SUMS")" = "$NMODS" ] ||
		{ echo "$NOM.essai : $NMODS modules attendus" >&2; exit 1; }
	mkdir -p "$D/hub-correctif"
	cp "$CORRECTIF" "$D/hub-correctif/bcm4775-shub.patch"
	[ "$(sha256sum < "$D/hub-correctif/bcm4775-shub.patch" | cut -d' ' -f1)" = "$SUMS_HUB" ] &&
		[ "$(stat -c %s "$D/hub-correctif/bcm4775-shub.patch")" = "$TAILLE_HUB" ] ||
		{ rm -rf "${D:?}/hub-correctif"; echo "correctif du hub : empreinte ou taille autre que celle du dépôt (refaire par l'outil, accord de x13alx)" >&2; exit 1; }
fi

(cd "$D/capteurs" && sha256sum -- * > SHA256SUMS.tmp && mv SHA256SUMS.tmp SHA256SUMS && cat SHA256SUMS)
echo "SUMS_PC=$(sha256sum < "$D/capteurs/SHA256SUMS" | cut -d' ' -f1)"
echo "serveur : python3 -m http.server 8765 --bind 127.0.0.1 --directory $D"
