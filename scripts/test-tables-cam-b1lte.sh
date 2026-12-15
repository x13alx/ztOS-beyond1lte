#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12
#
# test-tables-cam-b1lte : essai à vide (< 1 min, sans root, rien construit)
# de controle_tables_cam (devices/samsung-beyond1lte/layer.sh), le contrôle
# des tables de l'ultra grand-angle dans l'image (docs/versions/06-camera.md
# section 8).
#
#   scripts/test-tables-cam-b1lte.sh
#
# A : la fonction, extraite TELLE QUELLE de layer.sh, et son appel sur
#     l'image finie (build-b1lte-image.sh) ; le bloc de build-boot-b1lte.sh
#     qui écrit la provenance ; aucune table dans Git.
# B : une racine sans caméra (aujourd'hui) : acceptée.
# C : une racine bonne, faite des vraies tables (mk-s5k-tables.py sur setA.h
#     de SAM, si lisible ; sinon un conteneur fait ici) et de la provenance
#     écrite par le VRAI bloc de build-boot : acceptée ; puis des pièges,
#     chacun refusé.
# Variables : SAM.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
L=$SRC/devices/samsung-beyond1lte/layer.sh
BB=$SRC/scripts/build-boot-b1lte.sh
BI=$SRC/scripts/build-b1lte-image.sh
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@"; then KO "$n"; else OK "$n"; fi; }

# A
sed -n '/^controle_tables_cam() {$/,/^}$/p' "$L" > "$T/f.sh"
vrai "A1 controle_tables_cam dans le bloc controles-couche de layer.sh" \
	test "$(sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" | grep -c '^controle_tables_cam() {$')" = 1 -a -s "$T/f.sh"
# shellcheck source=/dev/null
. "$T/f.sh"
vrai "A2 appelé sur l'image finie par build-b1lte-image.sh" grep -qx 'controle_tables_cam "$R" ||' "$BI"
sed -n '/^		# provenance (06-camera.md section 8)/,/> "\$WM\/firmware\/ztos\/s5k3p9-b1lte.source"$/p' "$BB" | sed 's/^\t\t//' > "$T/prov.sh"
vrai "A3 build-boot écrit la provenance (six lignes) et l'ajoute à SHA256SUMS" \
	test "$(grep -c '^	"' "$T/prov.sh")" = 5 -a "$(grep -cF 'sha256sum firmware/ztos/s5k3p9-b1lte.bin firmware/ztos/s5k3p9-b1lte.source | tee -a SHA256SUMS' "$BB")" = 1
vrai "A4 aucune table dans Git (aucun fichier suivi ne commence par ZTS5K)" \
	test -z "$(git -C "$SRC" ls-files -z 2>/dev/null | xargs -0 -r grep -l --binary-files=binary -m1 '^ZTS5K' 2>/dev/null)"
vrai "A5 le pilote charge « ztos/s5k3p9-b1lte.bin » (chemin vu par request_firmware sous /usr/lib/firmware)" \
	grep -qF '.tables = "ztos/s5k3p9-b1lte.bin",' "$SRC/kernel/beyond1lte/camera/zcam-s5k-b1lte.c"

# racine RACINE : l'arborescence minimale qu'inspecte le contrôle
racine() { mkdir -p "$1/usr/lib/modules/7.3.7-ztos0.6-beyond1lte/extra" "$1/usr/lib/firmware" "$1/etc/ztos" "$1/usr/local/sbin" "$1/usr/share/licenses"; }

# B
racine "$T/b"
vrai "B1 racine sans caméra : acceptée" controle_tables_cam "$T/b"

# C : les tables
W=$T/work; mkdir -p "$W"
if command -v python3 >/dev/null && git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/cis/fimc-is-cis-3p9-setA.h > "$W/s5k3p9-setA.h" 2>/dev/null &&
	python3 -I "$SRC/scripts/mk-s5k-tables.py" "$W/s5k3p9-setA.h" "$W/s5k3p9-b1lte.bin" > /dev/null 2>&1; then
	OK "C0 vraies tables faites par mk-s5k-tables.py ($(stat -c %s "$W/s5k3p9-b1lte.bin") octets)"
else
	SAUTE "C0 SAM ou python3 absent : conteneur fait ici (3 tables de 2, 1, 1 entrées), provenance sans la vraie source"
	{ printf 'ZTS5K\0\0\1\x09\x31\x01\xa1\x03\x00\x00\x00'
	  printf '\x02\x00\x00\x00\x00\x01\x01\x00\x01\x02\x01\x02\x00\x01'
	  printf '\x01\x00\x00\x00\x00\x01\x01\x00\x01'
	  printf '\x01\x00\x00\x00\x00\x01\x01\x00\x01'; } > "$W/s5k3p9-b1lte.bin"
	echo faux > "$W/s5k3p9-setA.h"
fi
bonne() { # bonne RACINE : racine avec le pilote, les tables et leur provenance (vrai bloc de build-boot)
	local r=$1 WM=$1/wm WORK=$W
	racine "$r"; : > "$r/usr/lib/modules/7.3.7-ztos0.6-beyond1lte/extra/zcam-s5k-b1lte.ko"
	mkdir -p "$WM/firmware/ztos" "$r/usr/lib/firmware/ztos" "$r/usr/share/licenses/ztos-camera"
	# shellcheck source=/dev/null
	. "$T/prov.sh"
	install -m644 "$W/s5k3p9-b1lte.bin" "$r/usr/lib/firmware/ztos/"
	install -m644 "$WM/firmware/ztos/s5k3p9-b1lte.source" "$r/usr/share/licenses/ztos-camera/"
	rm -rf "${WM:?}"
}
bonne "$T/c"
if [ -s "$W/s5k3p9-setA.h" ] && [ "$(cat "$W/s5k3p9-setA.h")" != faux ]; then
	vrai "C1 racine bonne (vraies tables, provenance de build-boot) : acceptée" controle_tables_cam "$T/c"
else
	faux "C1 provenance sans la vraie source (empreinte épinglée absente) : refusée" controle_tables_cam "$T/c"
	sed -i "s/^sha256 de la source : .*/sha256 de la source : 59e9e8cb37226cf3b25400e3180f6a0ab8d96ceada3164a0b3fa5a89156afac5/" \
		"$T/c/usr/share/licenses/ztos-camera/s5k3p9-b1lte.source"
	vrai "C1 racine bonne (conteneur fait ici, empreinte de la source épinglée) : acceptée" controle_tables_cam "$T/c"
fi
n=0
piege() { # piege DESCRIPTION COMMANDE : une copie de la bonne racine, modifiée, refusée
	local d=$1; shift; n=$((n + 1))
	local r=$T/p$n F=$T/p$n/usr/lib/firmware/ztos/s5k3p9-b1lte.bin S=$T/p$n/usr/share/licenses/ztos-camera/s5k3p9-b1lte.source
	cp -a "$T/c" "$r"
	F=$F S=$S R=$r bash -c "$*" || { KO "C2 piège non posé : $d"; return; }
	faux "C2 refusé : $d" controle_tables_cam "$r"
}
piege "tables sans le pilote" 'rm "$R"/usr/lib/modules/*/extra/zcam-s5k-b1lte.ko'
piege "pilote sans les tables" 'rm -r "$R/usr/lib/firmware/ztos"'
piege "pilote sans tables ni provenance" 'rm -r "$R/usr/lib/firmware/ztos" "$R/usr/share/licenses/ztos-camera"'
piege "provenance seule" 'rm -r "$R/usr/lib/firmware/ztos" "$R"/usr/lib/modules/*/extra/zcam-s5k-b1lte.ko'
piege "pilote deux fois (deux noyaux)" 'mkdir -p "$R/usr/lib/modules/7.3.6/extra" && : > "$R/usr/lib/modules/7.3.6/extra/zcam-s5k-b1lte.ko"'
piege "un autre fichier dans firmware/ztos" ': > "$R/usr/lib/firmware/ztos/s5k3j1-b1lte.bin"'
piege "tables en lien" 'mv "$F" "$F.vrai" && ln -s s5k3p9-b1lte.bin.vrai "$F"'
piege "dossier ztos en lien" 'mv "$R/usr/lib/firmware/ztos" "$R/usr/lib/firmware/ztos.vrai" && ln -s ztos.vrai "$R/usr/lib/firmware/ztos"'
piege "tables en 755" 'chmod 755 "$F"'
piege "magie fausse" 'printf X | dd of="$F" bs=1 seek=0 conv=notrunc status=none'
piege "modèle autre (0x3108)" 'printf "\x08" | dd of="$F" bs=1 seek=8 conv=notrunc status=none'
piege "quatre tables annoncées" 'printf "\x04" | dd of="$F" bs=1 seek=12 conv=notrunc status=none'
piege "première table vide" 'printf "\x00\x00\x00\x00" | dd of="$F" bs=1 seek=16 conv=notrunc status=none'
piege "première table de 70000 entrées" 'printf "\x70\x11\x01\x00" | dd of="$F" bs=1 seek=16 conv=notrunc status=none'
piege "tronquées d'un octet" 'truncate -s -1 "$F"'
piege "un octet de plus" 'printf "\x00" >> "$F"'
piege "provenance absente" 'rm "$S"'
piege "provenance en lien" 'mv "$S" "$S.vrai" && ln -s s5k3p9-b1lte.source.vrai "$S"'
piege "provenance d'autres tables" 'sed -i "s/^sha256 des tables : ./sha256 des tables : 0/" "$S"'
piege "provenance d'une autre source" 'sed -i "s/^sha256 de la source : ./sha256 de la source : 0/" "$S"'
piege "provenance avec une ligne de plus" 'echo "note" >> "$S"'
piege "tables modifiées, provenance inchangée" 'printf "\x01" | dd of="$F" bs=1 seek=$(( $(stat -c %s "$F") - 1 )) conv=notrunc status=none'
piege "une copie dans /usr/lib/firmware" 'cp "$F" "$R/usr/lib/firmware/s5k3p9-b1lte.bin"'
piege "une copie dans /etc/ztos" 'cp "$F" "$R/etc/ztos/s5k3p9-b1lte.bin"'
piege "une copie dans /usr/local" 'cp "$F" "$R/usr/local/sbin/s5k3p9.bin"'
faux "C3 racine sans caméra avec une table égarée dans /usr/local : refusée" \
	bash -c '. "$1"; cp -a "$2" "$3" && cp "$4" "$3/usr/local/sbin/s5k3p9-b1lte.bin" && controle_tables_cam "$3"' _ "$T/f.sh" "$T/b" "$T/b2" "$W/s5k3p9-b1lte.bin"

echo "== $ok OK, $ko KO (test-tables-cam-b1lte, $saute sautés)"
[ "$ko" = 0 ]
