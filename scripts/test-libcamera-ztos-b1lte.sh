#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14
#
# test-libcamera-ztos-b1lte : banc du paquet libcamera de ztOS (paquets/libcamera,
# scripts/construire-libcamera-b1lte.sh, couche.d/40-s12-libcamera.sh,
# paquets.d/s12-camera.txt). 0.6, shell 12, vague 2, lot 2. Sans téléphone,
# sans construction (la construction est longue et annoncée à part).
#
# A correctif : s'applique sans flou à la source 0.7.2 (LC072) ; récepteur
#   accepté avec l'ISP logiciel ; aides de gain des deux capteurs (code =
#   32 x gain, comme le pilote) ; mires dans l'ordre du menu du pilote ; noms
#   des capteurs = ceux du pilote.
# B PKGBUILD : empreinte du correctif = celle épinglée ; étiquette = version ;
#   couche V4L2 coupée ; noms qui remplacent ceux d'Arch ; syntaxe.
# C script de construction : syntaxe ; refus hors root, avant tout.
# D fragment de couche : contrôle sur de fausses racines (sans libcamera,
#   la nôtre complète, celle d'Arch, sans IPA signée, sans cam, avec la couche
#   V4L2) ; pose sans LIBCAMERA_ZTOS : rien ; avec des empreintes fausses ou
#   un paquet de moins : arrêt.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
P=$SRC/paquets/libcamera
C=$SRC/kernel/beyond1lte/camera/zcam-s5k-b1lte.c
F=$SRC/devices/samsung-beyond1lte/couche.d/40-s12-libcamera.sh
LC072=${LC072:-$HOME/src/camera-05/libcamera-src/libcamera-0.7.2}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@"; then KO "$n"; else OK "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
X=$P/0001-ztos-galaxy-s10.patch

# A
if [ -d "$LC072/src" ]; then
	cp -r "$LC072" "$T/lc"
	vrai "A1 correctif appliqué sans flou à libcamera 0.7.2" bash -c 'cd "$1" && patch -p1 -F0 --quiet < "$2"' _ "$T/lc" "$X"
	vrai "A2 récepteur zcam-csis-b1lte dans la table, avec l'ISP logiciel" \
		grep -qF '{ "zcam-csis-b1lte", {}, true },' "$T/lc/src/libcamera/pipeline/simple/simple.cpp"
else SAUTE "A1-A2 source 0.7.2 absente ($LC072)"; fi
vrai "A3 le même nom que celui posé par le pilote (ZCS_NOM_LIBCAMERA)" \
	grep -qx '#define ZCS_NOM_LIBCAMERA	"zcam-csis-b1lte"' "$SRC/kernel/beyond1lte/camera/zcam-csis-b1lte.c"
vrai "A4 gain = code / 32 (AnalogueGainLinear{ 1, 0, 0, 32 }), noir 4096 ; le pilote : 0x20 = x1" \
	bash -c 'grep -q "^+		gain_ = AnalogueGainLinear{ 1, 0, 0, 32 };" "$1" && grep -q "^+		blackLevel_ = 4096;" "$1" &&
		grep -q "#define ZS_GAIN_MIN		0x20	/\* x1 (code = gain x 32) \*/" "$2"' _ "$X" "$C"
egal "A5 aides et propriétés pour les deux noms du pilote" "s5k2l4 s5k3p9|s5k2l4 s5k3p9" \
	"$(grep '^+' "$X" | grep -o 'REGISTER_CAMERA_SENSOR_HELPER("[a-z0-9]*"' | grep -o '"[a-z0-9]*"' | tr -d '"' | sort | paste -sd' ')|$(grep -o '^+		{ "s5k[0-9a-z]*", {' "$X" | grep -o 's5k[0-9a-z]*' | sort | paste -sd' ')"
vrai "A5b et ce sont les noms des modèles du pilote" \
	bash -c 'grep -q "^	.name = \"s5k3p9\",$" "$1" && grep -q "^	.name = \"s5k2l4\",$" "$1"' _ "$C"
egal "A6 mires : ordre du menu du pilote (Disabled, Solid, Bars, Fade, PN9)" \
	"Off 0|SolidColor 1|ColorBars 2|ColorBarsFadeToGray 3|Pn9 4" \
	"$(grep -oE 'TestPatternMode[A-Za-z0-9]+, [0-9]' "$X" | head -5 | sed 's/TestPatternMode//; s/,//' | paste -sd'|')"
vrai "A6b le menu du pilote est bien dans cet ordre" \
	grep -q '"Disabled", "Solid Colour", "Colour Bars", "Fade To Grey Colour Bars", "PN9",' "$C"

# B
vrai "B1 empreinte du correctif = celle du PKGBUILD" \
	bash -c 'grep -q "$(sha512sum "$1" | cut -d" " -f1)" "$2"' _ "$X" "$P/PKGBUILD"
vrai "B2 syntaxe du PKGBUILD ; version 0.7.2, étiquette v\$pkgver" \
	bash -c 'bash -n "$1" && source "$1" && [ "$pkgver" = 0.7.2 ] && [ "${source[0]}" = "libcamera::git+$_url#tag=v$pkgver" ]' _ "$P/PKGBUILD"
vrai "B3 couche V4L2 coupée, pipelines simple et uvcvideo, IPA simple, sans tests ni docs" \
	bash -c 'grep -qx "    -D v4l2=disabled" "$1" && grep -qx "    -D pipelines=simple,uvcvideo" "$1" && grep -qx "    -D ipas=simple" "$1" &&
		grep -qx "    -D test=false" "$1" && grep -qx "    -D documentation=disabled" "$1"' _ "$P/PKGBUILD"
vrai "B4 les trois paquets remplacent ceux d'Arch (provides, conflicts, replaces)" \
	bash -c 'for n in "" -ipa -tools; do grep -q "conflicts=(libcamera$n)" "$1" && grep -q "replaces=(libcamera$n)" "$1" || exit 1; done' _ "$P/PKGBUILD"
vrai "B5 aarch64 seulement" grep -qx 'arch=(aarch64)' "$P/PKGBUILD"

# C
S=$SRC/scripts/construire-libcamera-b1lte.sh
vrai "C1 syntaxe du script de construction" bash -n "$S"
if [ "$(id -u)" != 0 ]; then
	vrai "C2 refus hors root, avant tout" bash -c 'out=$(bash "$1" 2>&1); [ $? = 1 ] && grep -q "à lancer en root" <<< "$out"' _ "$S"
else SAUTE "C2 lancé en root"; fi
vrai "C3 la sortie est vérifiée : le nom du récepteur dans la bibliothèque" grep -q "grep -aq 'zcam-csis-b1lte'" "$S"

# D
step() { echo "STEP $*" >> "$T/step"; }
die() { echo "DIE $*" >> "$T/die"; exit 1; }	# dans un sous-shell, comme le die de la construction
ch() { echo "CH $*" >> "$T/ch"; }
# shellcheck disable=SC1090
. "$F"
racine() {	# racine DOSSIER [nom|ipa|cam|v4l2]… : fausse racine
	local r=$1; shift
	mkdir -p "$r/usr/lib/libcamera/ipa" "$r/usr/bin"
	for x; do case $x in
		nom) printf 'xx zcam-csis-b1lte xx' > "$r/usr/lib/libcamera.so.0.7.2" ;;
		arch) printf 'xx qcom-camss xx' > "$r/usr/lib/libcamera.so.0.7.2" ;;
		ipa) : > "$r/usr/lib/libcamera/ipa/ipa_soft_simple.so"; : > "$r/usr/lib/libcamera/ipa/ipa_soft_simple.so.sign" ;;
		cam) : > "$r/usr/bin/cam"; chmod 755 "$r/usr/bin/cam" ;;
		v4l2) : > "$r/usr/lib/libcamera/v4l2-compat.so" ;;
	esac; done
}
racine "$T/r0"
vrai "D1 sans libcamera : accepté (coupé)" controle_s12_libcamera "$T/r0"
racine "$T/r1" nom ipa cam
vrai "D2 la nôtre, avec IPA signée et cam : acceptée" controle_s12_libcamera "$T/r1"
racine "$T/r2" arch ipa cam
faux "D3 celle d'Arch (sans notre récepteur) : refusée" controle_s12_libcamera "$T/r2"
racine "$T/r3" nom cam
faux "D4 sans IPA signée : refusée" controle_s12_libcamera "$T/r3"
racine "$T/r4" nom ipa
faux "D5 sans cam : refusée" controle_s12_libcamera "$T/r4"
racine "$T/r5" nom ipa cam v4l2
faux "D6 avec la couche V4L2 de compatibilité : refusée" controle_s12_libcamera "$T/r5"
R=$T/rp; mkdir -p "$R"; : > "$T/ch"; : > "$T/die"
( LIBCAMERA_ZTOS= pose_s12_libcamera )
vrai "D7 pose sans LIBCAMERA_ZTOS : rien d'installé, dit" bash -c '[ ! -s "$1/ch" ] && grep -q "rien d.installé" "$1/step"' _ "$T"
mkdir -p "$T/pk"; for n in libcamera-ztos-0.7.2-1 libcamera-ztos-ipa-0.7.2-1 libcamera-ztos-tools-0.7.2-1; do echo "$n" > "$T/pk/$n-aarch64.pkg.tar.xz"; done
(cd "$T/pk" && sha256sum ./*.pkg.tar.xz | sed 's#  \./#  #' > SHA256SUMS)
( LIBCAMERA_ZTOS=$T/pk pose_s12_libcamera )
vrai "D8 pose avec trois paquets aux bonnes empreintes : pacman -U, cache retiré" \
	bash -c 'grep -q "^CH sh -c pacman -U --noconfirm --needed /var/cache/ztos-paquets/libcamera-ztos-" "$1/ch" && [ ! -e "$1/rp/var/cache/ztos-paquets" ] && [ ! -s "$1/die" ]' _ "$T"
echo faux >> "$T/pk/libcamera-ztos-ipa-0.7.2-1-aarch64.pkg.tar.xz"; : > "$T/ch"; : > "$T/die"
( LIBCAMERA_ZTOS=$T/pk pose_s12_libcamera ) > /dev/null 2>&1
vrai "D9 empreinte fausse : arrêt, rien d'installé" bash -c 'grep -q "empreintes fausses" "$1/die" && [ ! -s "$1/ch" ]' _ "$T"
sed -i '/tools/d' "$T/pk/SHA256SUMS"; : > "$T/ch"; : > "$T/die"
( LIBCAMERA_ZTOS=$T/pk pose_s12_libcamera ) > /dev/null 2>&1
vrai "D10 un paquet de moins : arrêt" bash -c 'grep -q "3 attendus" "$1/die" && [ ! -s "$1/ch" ]' _ "$T"

echo "== $ok OK, $ko KO${saute:+, $saute sautés}"
[ "$ko" = 0 ]
