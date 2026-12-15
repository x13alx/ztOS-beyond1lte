#!/bin/bash
# test-extraire-correctif-hub-boot : essai (< 10 s) de
# scripts/extraire-correctif-hub-boot.sh. Écrit pour ztOS beyond1lte,
# 2026-12-12 (0.6, ligne 9). Sans root, sans téléphone.
#
# A : sur de faux boot.img (trois correctifs, comme le vrai, empreintes
#     d'essai) : le bon extrait, octet pour octet ; refus d'un autre
#     boot.img, d'un noyau sans correctif, de deux correctifs à la même
#     empreinte, d'un correctif coupé (octet suivant non nul) ; rien d'écrit
#     après un refus ; un ancien fichier remplacé, pas de .new qui traîne.
# B : si le vrai boot.img de HWC1 est là (firmware/extrait/, hors dépôt) :
#     extraction réelle, empreinte épinglée, et identique au correctif tiré
#     des sources de Samsung (ZT_HUB_PATCH, s'il est là).
#     ZT_BOOT_IMG : un autre chemin du boot.img de HWC1 (worktree : celui du
#     dépôt principal).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
X=$SRC/scripts/extraire-correctif-hub-boot.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
vrai() { local n=$1; shift; if "$@" >/dev/null 2>&1; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@" >/dev/null 2>&1; then KO "$n"; else OK "$n"; fi; }

# A : faux noyau. Trois « correctifs » de 300 octets, chacun suivi d'un nul
patch() {	# patch CRC LETTRE : 300 octets exactement, en-tête compris
	{ printf '<FormatVersion=0x00010003>\n<Crc=%s>\n' "$1"; head -c 400 /dev/zero | tr '\0' "$2"; } | head -c 300
}
mkboot() {	# mkboot FICHIER : le faux noyau ; écrit aussi $T/bon
	{ head -c 5000 /dev/urandom | tr -d '<'; patch 236 a; printf '\0'; head -c 777 /dev/urandom | tr -d '<'
	  patch 151 b; printf '\0'; patch 65 c; printf '\0xyz'; } > "$1"
	patch 236 a | head -c 300 > "$T/bon"
}
mkboot "$T/boot.img"
sha() { sha256sum < "$1" | cut -d' ' -f1; }
run() { ZT_BOOT_SHA=$(sha "$T/boot.img") ZT_HUB_SHA=$(sha "$T/bon") ZT_HUB_TAILLE=300 bash "$X" "$@"; }
run "$T/boot.img" "$T/o1" > "$T/log" 2>&1
vrai "A1 extrait" test -f "$T/o1/brcm/bcm4775-shub.patch"
vrai "A2 octet pour octet" cmp -s "$T/o1/brcm/bcm4775-shub.patch" "$T/bon"
vrai "A3 trois débuts vus" test "$(grep -c 'début de correctif' "$T/log")" = 3
vrai "A4 pas de .new" test ! -e "$T/o1/brcm/bcm4775-shub.patch.new"
vrai "A5 mode 644" test "$(stat -c %a "$T/o1/brcm/bcm4775-shub.patch")" = 644
echo ancien > "$T/o1/brcm/bcm4775-shub.patch"
run "$T/boot.img" "$T/o1" > /dev/null 2>&1
vrai "A6 ancien fichier remplacé" cmp -s "$T/o1/brcm/bcm4775-shub.patch" "$T/bon"
faux "A7 autre boot.img refusé" env ZT_BOOT_SHA=0000 ZT_HUB_SHA="$(sha "$T/bon")" ZT_HUB_TAILLE=300 bash "$X" "$T/boot.img" "$T/o2"
vrai "A7b … rien d'écrit" test ! -e "$T/o2"
head -c 3000 /dev/urandom | tr -d '<' > "$T/vide.img"
faux "A8 noyau sans correctif refusé" env ZT_BOOT_SHA="$(sha "$T/vide.img")" ZT_HUB_SHA="$(sha "$T/bon")" ZT_HUB_TAILLE=300 bash "$X" "$T/vide.img" "$T/o3"
vrai "A8b … rien d'écrit" test ! -e "$T/o3/brcm/bcm4775-shub.patch"
{ cat "$T/boot.img"; cat "$T/bon"; printf '\0'; } > "$T/deux.img"
faux "A9 deux correctifs à l'empreinte épinglée refusés" env ZT_BOOT_SHA="$(sha "$T/deux.img")" ZT_HUB_SHA="$(sha "$T/bon")" ZT_HUB_TAILLE=300 bash "$X" "$T/deux.img" "$T/o4"
vrai "A9b … rien d'écrit" test ! -e "$T/o4/brcm/bcm4775-shub.patch"
{ head -c 100 /dev/urandom | tr -d '<'; cat "$T/bon"; printf 'Z'; } > "$T/coupe.img"
faux "A10 correctif coupé (octet suivant non nul) refusé" env ZT_BOOT_SHA="$(sha "$T/coupe.img")" ZT_HUB_SHA="$(sha "$T/bon")" ZT_HUB_TAILLE=300 bash "$X" "$T/coupe.img" "$T/o5"
vrai "A10b … rien d'écrit" test ! -e "$T/o5/brcm/bcm4775-shub.patch"
faux "A11 sans argument : usage" bash "$X"

# B : le vrai boot.img de HWC1
B=${ZT_BOOT_IMG:-$SRC/firmware/extrait/HWC1/img/boot.img}
P=${ZT_HUB_PATCH:-$HOME/src/capteurs-05/firmware/brcm/bcm4775-shub.patch}
if [ -f "$B" ]; then
	if bash "$X" "$B" "$T/vrai" > "$T/vlog" 2>&1; then
		OK "B1 extraction réelle ($B)"
		vrai "B2 empreinte épinglée" test "$(sha "$T/vrai/brcm/bcm4775-shub.patch")" = 1ee83ff2209f8e545119aa3bb63953b633a3ccd8b164a370c4259d651caf2fe5
		vrai "B3 décalage 41 933 984" grep -q 'décalage 41933984,' "$T/vlog"
		if [ -f "$P" ]; then vrai "B4 identique au correctif tiré des sources de Samsung" cmp -s "$T/vrai/brcm/bcm4775-shub.patch" "$P"
		else echo "--  B4 $P absent"; fi
	else
		KO "B1 extraction réelle"; sed 's/^/    /' "$T/vlog"
	fi
else
	echo "--  B boot.img de HWC1 absent ($B) : non essayé"
fi
echo "== $ok OK, $ko KO (test-extraire-correctif-hub-boot)"
[ "$ko" = 0 ]
