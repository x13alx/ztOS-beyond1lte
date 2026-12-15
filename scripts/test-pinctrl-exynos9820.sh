#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-04
#
# test-pinctrl-exynos9820.sh : test à vide de la table pinctrl du 9820
# (marche de préparation de H2, docs/etudes/etude-capteurs-2.md, D-C2-1 : P1), sur
# le PC, sans téléphone ni noyau construit. Moins d'une minute.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-pinctrl-exynos9820.sh
# Il faut : bash, python3, cpp, dtc, fdtget, fdtput, git, coreutils ;
#   LINUX  arbre 7.3.7 non modifié (~/src/linux-7.3.7), lu seulement ;
#   SAM    noyau Samsung (~/src/samsung-ref/k9820, lu par git show) : sans
#          lui, la partie B est sautée (signalé) ;
#   OM     fichier pinctrl-exynos-arm64.c d'OM 20f4947
#          (~/src/om-pinctrl-20f4947) : sans lui, B2 est sautée ;
#   BASE   référence pour la partie D (5ae7116, lot-044 avant la table), lue par
#          git archive ; ou BASE_K, dossier des sources du DT de la
#          référence (kernel/beyond1lte), quand git ne lit pas le dépôt
#          (worktree créé sous Windows) ; sans l'une ni l'autre, la
#          comparaison de D est sautée (signalé).
#
# Parties :
#   A  correctif sur une copie des trois fichiers de LINUX : appliqué, rejoué
#      sans changement, arbre à moitié corrigé refusé, ancre absente refusée
#   B  table ajoutée contre celle de Samsung (exynos9820_pin_banks0..7 de
#      SAM : nombre de broches, décalage, groupe d'EINT, FLTCON, type de
#      banc) ; B2 : identique octet pour octet au bloc d'OM
#   C  type des bancs : GS101_PIN_BANK_EINTG utilise exynos850_bank_type_off,
#      mêmes largeurs que exynos9810_bank_type_off de Samsung
#   D  DT (profil minimal et profil root) : PERIC0/PERIC1 présents,
#      désactivés, sans état pinctrl ni horloge, bancs = table, alias 5 et 6 ;
#      ALIVE inchangé ; le DTB moins ces nœuds et ces alias est identique à
#      celui de BASE (aucun autre changement)
#   E  câblage dans build-boot-b1lte.sh
#   F  BOOT d'essai de H2a (PERIC=1, 2026-12-04) : choix_peric et
#      controle_dtb_peric rejoués depuis build-boot-b1lte.sh ; DTB root sans
#      et avec exynos9820-beyond1lte-peric.dtsi, chacun accepté avec sa
#      valeur et refusé avec l'autre ; pièges (consommateur gpio, état
#      pinctrl, horloge, banc retiré, alias, nœud SPI17) ; câblage
#   G  fonctions de lecture de docs/procedures/procedure-capteurs.md, exécutées contre
#      un faux devmem : jamais d'écriture, exactement les adresses de la
#      table (B), arrêts (EINT en attente non masquée, broche EINT non
#      masquée, SVC, porte GPIO fermée : rien de ce contrôleur n'est lu)
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
OM=${OM:-$HOME/src/om-pinctrl-20f4947}
# lot-044 juste avant la fusion de capteurs-h2 (a4b1fe8) : depuis, lot-044
# porte lui-même les deux nœuds
BASE=${BASE:-5ae7116}
BB=$SRC/scripts/build-boot-b1lte.sh
PATCH=$SRC/scripts/patch-pinctrl-exynos9820.py
K=$SRC/kernel/beyond1lte
for c in python3 cpp dtc fdtget fdtput git; do command -v $c >/dev/null || { echo "$c introuvable" >&2; exit 1; }; done
PS=drivers/pinctrl/samsung
[ -f "$LINUX/$PS/pinctrl-exynos-arm64.c" ] || { echo "$LINUX/$PS introuvable (LINUX=...)" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

OK=0 KO=0 SAUTE=0
ok() { echo "  OK   $1"; OK=$((OK + 1)); }
ko() { echo "  ECHEC $1"; KO=$((KO + 1)); }
saute() { echo "  SAUTÉ $1"; SAUTE=$((SAUTE + 1)); }
vrai() { local t=$1; shift; if "$@" >/dev/null 2>&1; then ok "$t"; else ko "$t"; fi; }
faux() { local t=$1; shift; if "$@" >/dev/null 2>&1; then ko "$t"; else ok "$t"; fi; }
egal() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1"; echo "       attendu : [$2]"; echo "       obtenu  : [$3]"; fi; }

# arbre ARBRE : copie des trois fichiers touchés (et de pinctrl-exynos.h)
arbre() {
	mkdir -p "$1/$PS"
	cp "$LINUX/$PS"/pinctrl-exynos-arm64.c "$LINUX/$PS"/pinctrl-samsung.c \
		"$LINUX/$PS"/pinctrl-samsung.h "$LINUX/$PS"/pinctrl-exynos.h "$1/$PS/"
}
somme() { (cd "$1/$PS" && sha256sum pinctrl-exynos-arm64.c pinctrl-samsung.c pinctrl-samsung.h); }

echo "A. correctif"
arbre "$T/a"
vrai "appliqué à 7.3.7" python3 -I "$PATCH" "$T/a"
A1=$(somme "$T/a")
vrai "rejoué : accepté" python3 -I "$PATCH" "$T/a"
egal "rejoué : rien ne change" "$A1" "$(somme "$T/a")"
egal "of_match : 9820 juste avant 990" 'samsung,exynos9820-pinctrl|&exynos9820_of_data|samsung,exynos990-pinctrl' \
	"$(grep -A2 '"samsung,exynos9820-pinctrl"' "$T/a/$PS/pinctrl-samsung.c" | grep -o 'samsung,exynos9[0-9]*-pinctrl\|&exynos9820_of_data' | paste -sd'|')"
egal "extern exynos9820_of_data : une fois" 1 "$(grep -c '^extern const struct samsung_pinctrl_of_match_data exynos9820_of_data;$' "$T/a/$PS/pinctrl-samsung.h")"
# seules des lignes ajoutées, aucune retirée
egal "aucune ligne de 7.3.7 retirée" 0 "$(diff <(cat "$LINUX/$PS"/pinctrl-exynos-arm64.c "$LINUX/$PS"/pinctrl-samsung.[ch]) <(cat "$T/a/$PS"/pinctrl-exynos-arm64.c "$T/a/$PS"/pinctrl-samsung.[ch]) | grep -c '^<' || true)"
arbre "$T/a2"
sed -i 's/"samsung,exynos990-pinctrl",/"samsung,exynos990-pinctrl",\n\t\t.data = \&exynos990_of_data },\n\t{ .compatible = "samsung,exynos9820-pinctrl",/' "$T/a2/$PS/pinctrl-samsung.c"
faux "arbre à moitié corrigé : refusé" python3 -I "$PATCH" "$T/a2"
arbre "$T/a3"
sed -i 's/^const struct samsung_pinctrl_of_match_data exynos9810_of_data __initconst = {$/const struct samsung_pinctrl_of_match_data exynos9810_of_data = {/' "$T/a3/$PS/pinctrl-exynos-arm64.c"
faux "ancre absente : refusé" python3 -I "$PATCH" "$T/a3"
egal "ancre absente : arbre laissé intact" "$(cd "$LINUX/$PS" && sha256sum pinctrl-samsung.c pinctrl-samsung.h)" \
	"$(cd "$T/a3/$PS" && sha256sum pinctrl-samsung.c pinctrl-samsung.h)"

# bancs FICHIER STYLE : une ligne « contrôleur banc broches décalage eint fltcon type »
# par banc de exynos9820_pin_banks0..7 ; STYLE ml (macros de 7.3.7) ou sam
bancs() {
	python3 -I - "$1" "$2" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
style = sys.argv[2]
for ctl in range(8):
    m = re.search(r'exynos9820_pin_banks%d\[\][^{]*\{(.*?)\n\};' % ctl, s, re.S)
    if not m:
        sys.exit('exynos9820_pin_banks%d absent' % ctl)
    for line in m.group(1).splitlines():
        line = line.strip()
        if not line or line.startswith('//'):
            continue
        if style == 'ml':
            b = re.fullmatch(r'(GS101|EXYNOS850)_PIN_BANK_EINT([GWN])\((\w+), (\w+), "(\w+)"(?:, (\w+), (\w+))?\),', line)
            if not b:
                sys.exit('ligne inconnue : ' + line)
            kind, pins, reg, name, offs, flt = b.group(2, 3, 4, 5, 6, 7)
            typ = 'off' if kind == 'G' else 'alive'
        else:
            b = re.fullmatch(r'EXYNOS9_PIN_BANK_EINT([GWN])\(exynos9810_bank_type_(\w+), (\w+), (\w+), "(\w+)"(?:, (\w+), (\w+))?\),', line)
            if not b:
                sys.exit('ligne inconnue : ' + line)
            kind, typ, pins, reg, name, offs, flt = b.groups()
        v = lambda x: '-' if x is None else '%#x' % int(x, 0)
        print(ctl, name, int(pins, 0), v(reg), kind, v(offs), v(flt), typ)
PY
}

echo "B. table contre Samsung"
bancs "$T/a/$PS/pinctrl-exynos-arm64.c" ml > "$T/ml.txt" && ok "table ajoutée lue ($(wc -l < "$T/ml.txt") bancs)" || ko "table ajoutée lue"
if git -C "$SAM" rev-parse -q --verify HEAD >/dev/null 2>&1; then
	git -C "$SAM" show HEAD:drivers/pinctrl/samsung/pinctrl-exynos-arm64.c > "$T/sam.c"
	bancs "$T/sam.c" sam > "$T/sam.txt" && ok "table de SAM lue ($(wc -l < "$T/sam.txt") bancs)" || ko "table de SAM lue"
	if diff "$T/sam.txt" "$T/ml.txt" > "$T/diff-sam.txt"; then ok "8 contrôleurs : bancs, broches, décalages, EINT, FLTCON, types = SAM"
	else ko "table différente de SAM"; cat "$T/diff-sam.txt"; fi
	for b in gpg0 gpg4 gph0; do
		vrai "$b présent (chemin du hub)" grep -q " $b " "$T/ml.txt"
	done
	egal "PERIC0 (contrôleur 5)" "gpp0 gpp1 gpp2 gpp3 gpg0 gpg1 gpg2 gpg4" "$(awk '$1 == 5 { print $2 }' "$T/ml.txt" | paste -sd' ')"
	egal "PERIC1 (contrôleur 6)" "gpp4 gpp5 gpp6 gpc0 gpc1 gpd0 gpg3 gph0 gph1" "$(awk '$1 == 6 { print $2 }' "$T/ml.txt" | paste -sd' ')"
else
	saute "SAM absent ($SAM) : table non comparée"
fi
if [ -f "$OM/pinctrl-exynos-arm64.c" ]; then
	python3 -I - "$OM/pinctrl-exynos-arm64.c" "$T/a/$PS/pinctrl-exynos-arm64.c" <<'PY' && ok "B2 bloc 9820 = OM 20f4947, octet pour octet" || ko "B2 bloc 9820 différent d'OM"
import re, sys
def bloc(p):
    s = open(p).read()
    m = re.search(r'/\* pin banks of exynos9820 pin-controller 0 \(ALIVE\) \*/.*?exynos9820_of_data __initconst = \{.*?\n\};\n', s, re.S)
    return m.group(0) if m else None
a, b = bloc(sys.argv[1]), bloc(sys.argv[2])
sys.exit(0 if a and a == b else 1)
PY
else
	saute "B2 : OM absent ($OM)"
fi

echo "C. type des bancs"
egal "GS101_PIN_BANK_EINTG : exynos850_bank_type_off" 1 \
	"$(sed -n '/^#define GS101_PIN_BANK_EINTG(/,/^$/p' "$LINUX/$PS/pinctrl-exynos.h" | grep -c '&exynos850_bank_type_off,')"
egal "exynos850_bank_type_off : CON 4, DAT 1, PUD 4, DRV 4, CONPDN 2, PUDPDN 4" '.fld_width = { 4, 1, 4, 4, 2, 4, },' \
	"$(sed -n '/^static const struct samsung_pin_bank_type exynos850_bank_type_off  = {$/,/^};$/p' "$LINUX/$PS/pinctrl-exynos-arm64.c" | grep -o '\.fld_width = {[^}]*},')"
if [ -f "$T/sam.c" ]; then
	egal "exynos9810_bank_type_off de SAM : mêmes largeurs" '.fld_width = { 4, 1, 4, 4, 2, 4, },' \
		"$(sed -n '/^static struct samsung_pin_bank_type exynos9810_bank_type_off  = {$/,/^};$/p' "$T/sam.c" | grep -o '\.fld_width = {[^}]*},')"
fi

# dts PROFIL SOURCES DOSSIER : sources du DT assemblées comme build-boot-b1lte.sh
dts() {
	local p=$1 k=$2 d=$3 f=$3/exynos9820-beyond1lte.dts
	mkdir -p "$d"
	cp "$k/exynos9820.dtsi" "$k/exynos9820-beyond1lte.dts" "$k"/exynos9820-beyond1lte-*.dtsi "$d/"
	printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n' >> "$f"
	if [ "$p" = root ]; then
		printf '#include "exynos9820-beyond1lte-%s.dtsi"\n' touch keys decon ufs pcie gpu >> "$f"
		printf '\n#include "exynos9820-beyond1lte-mem.dtsi"\n' >> "$f"
	fi
}
dtb() {
	cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I "$1" -I "$LINUX/include" \
		"$1/exynos9820-beyond1lte.dts" -o "$1/pre.dts" 2>"$1/cpp.log" &&
		dtc -q -I dts -O dtb -o "$1/b.dtb" "$1/pre.dts" 2>"$1/dtc.log"
}

echo "D. DT"
mkdir -p "$T/base"
if [ -n "${BASE_K:-}" ]; then
	BK=$BASE_K
elif git -C "$SRC" archive "$BASE" kernel/beyond1lte 2>/dev/null | tar -x -C "$T/base" 2>/dev/null; then
	BK=$T/base/kernel/beyond1lte
else
	BK=
fi
if [ -n "$BK" ] && [ -f "$BK/exynos9820.dtsi" ]; then ok "sources du DT de référence : ${BASE_K:-$BASE}"
else BK=; saute "référence absente (git illisible ici, BASE_K vide) : comparaison au DTB de $BASE sautée"; fi
for p in minimal root; do
	dts "$p" "$K" "$T/d-$p"
	if dtb "$T/d-$p"; then ok "$p : cpp + dtc"; else ko "$p : cpp + dtc"; cat "$T/d-$p"/*.log; continue; fi
	D=$T/d-$p/b.dtb
	for n in 10430000:380:peric0 10830000:407:peric1; do
		a=${n%%:*} r=${n#*:}; i=${r%%:*} nom=${r#*:}
		P=/soc@0/pinctrl@$a
		egal "$p, $nom : compatible" samsung,exynos9820-pinctrl "$(fdtget -t s "$D" $P compatible)"
		egal "$p, $nom : désactivé" disabled "$(fdtget -t s "$D" $P status)"
		egal "$p, $nom : interruption SPI $i niveau haut" "0 $i 4" "$(fdtget -t u "$D" $P interrupts)"
		egal "$p, $nom : reg" "$((0x$a)) 4096" "$(fdtget -t u "$D" $P reg)"
		egal "$p, $nom : propriétés (ni horloge ni état pinctrl)" "compatible reg interrupts status" "$(fdtget -p "$D" $P | paste -sd' ')"
		c=$([ $nom = peric0 ] && echo 5 || echo 6)
		egal "$p, $nom : bancs = table (contrôleur $c)" \
			"$(awk -v c=$c '$1 == c { print $2 "-gpio-bank" }' "$T/ml.txt" | paste -sd' ')" "$(fdtget -l "$D" $P | paste -sd' ')"
		egal "$p, alias pinctrl$c" "$P" "$(fdtget -t s "$D" /aliases pinctrl$c)"
	done
	egal "$p, ALIVE : toujours exynos990" samsung,exynos990-pinctrl "$(fdtget -t s "$D" /soc@0/pinctrl@15850000 compatible)"
	egal "$p, alias pinctrl0 : ALIVE" /soc@0/pinctrl@15850000 "$(fdtget -t s "$D" /aliases pinctrl0)"
	# aucun autre changement : sans les deux nœuds et les deux alias, le DTB
	# décompilé est celui de BASE
	[ -n "$BK" ] || continue
	dts "$p" "$BK" "$T/b-$p"
	if dtb "$T/b-$p"; then ok "$p, référence : cpp + dtc"; else ko "$p, référence : cpp + dtc"; cat "$T/b-$p"/*.log; continue; fi
	cp "$D" "$T/sans.dtb"
	fdtput -r "$T/sans.dtb" /soc@0/pinctrl@10430000 /soc@0/pinctrl@10830000
	fdtput -d "$T/sans.dtb" /aliases pinctrl5
	fdtput -d "$T/sans.dtb" /aliases pinctrl6
	dtc -q -s -I dtb -O dts "$T/sans.dtb" > "$T/sans.dts"
	dtc -q -s -I dtb -O dts "$T/b-$p/b.dtb" > "$T/base.dts"
	if diff "$T/base.dts" "$T/sans.dts" > "$T/diff-dt.txt"; then ok "$p : rien d'autre ne change par rapport à $BASE"
	else ko "$p : autre changement par rapport à $BASE"; head -20 "$T/diff-dt.txt"; fi
done
# aucun consommateur : aucune référence aux bancs PERIC hors de leur
# définition (les deux alias mis à part). ztOS 0.5 : les dtsi du hub, du
# flash et de la caméra, inclus seulement avec HUB=1, FLASH=1 et CAM=1, sont
# les consommateurs déclarés (relus par scripts/test-essai-capteurs-b1lte.sh,
# controle_dtb_cam et test-cam-boot-b1lte). ztOS 0.5.2 (052-bluetooth,
# ajouté à la fusion dans integration-052) : le dtsi du Bluetooth, inclus
# seulement avec BT=1 (qui exige PERIC=1), BT_WAKE sur gpg2-0 (relu par
# controle_dtb_bt et test-zbt-b1lte). ztOS 0.5.2 (052-max77705-m3) : le dtsi
# du vibreur, inclus seulement avec VIBREUR=1 (qui exige PERIC=1), gpg1-7 et
# gpp3-1 (relu par controle_dtb_vibreur et test-vibreur-b1lte) ; 0.6 : le
# dtsi de l'ultra grand-angle, inclus seulement avec CAM06=1 (qui exige
# PERIC=1), reset sur gpg0-3 (relu par controle_dtb_cam06 et test-cam-boot) ;
# 0.6 (lot M5, sortie vidéo par le câble, shell 13) : le dtsi du DP, inclus
# par AUCUN profil et son nœud « disabled », gpg0-4, gpg1-6, gpg4-0 (relu par
# test-dp-b1lte : « disabled, inclus par aucun profil ») ; 0.6 (shell 12, lot
# 3) : le dtsi de la caméra principale, inclus par aucune construction encore
# (son en-tête), reset sur gpg2-6, monté avec PERIC par test-cam-principal-b1lte
egal "aucune référence &gp[pgcdh]N ni &pinctrl_peric dans les sources (hors alias, dtsi de H2a, du hub, du flash, des caméras, du Bluetooth, du vibreur et du DP)" 0 \
	"$(ls "$K"/*.dts "$K"/*.dtsi | grep -v -e '-hub\.dtsi$' -e '-flash\.dtsi$' -e '/exynos9820-beyond1lte-cam\.dtsi$' -e '/exynos9820-beyond1lte-cam-ugA\.dtsi$' -e '/exynos9820-beyond1lte-cam-principal\.dtsi$' -e '/exynos9820-beyond1lte-bt\.dtsi$' -e '/exynos9820-beyond1lte-vibreur\.dtsi$' -e '/exynos9820-beyond1lte-dp\.dtsi$' | xargs cat | grep -v '^	*pinctrl[56] = &pinctrl_peric[01];$' | grep -v '^&pinctrl_peric[01] {$' |
		grep -c '&\(gp[pgcdh][0-9]\|pinctrl_peric[01]\)\b' || true)"
egal "dtsi de H2a : seulement status = \"okay\" sur les deux nœuds" '&pinctrl_peric0 {|status = "okay";|};|&pinctrl_peric1 {|status = "okay";|};' \
	"$(grep -v '^ \*\|^/\*\|^//\|^$' "$K/exynos9820-beyond1lte-peric.dtsi" | sed 's/^\t*//' | paste -sd'|')"

echo "E. câblage"
vrai "build-boot-b1lte.sh : correctif appliqué" grep -qxF 'python3 -I "$ROOT/scripts/patch-pinctrl-exynos9820.py" "$SRC"' "$BB"
ligne() { grep -nxF "$1" "$BB" | cut -d: -f1 | head -1; }
L1=$(ligne 'python3 -I "$ROOT/scripts/patch-brcmfmac-ordering.py" "$SRC"')
L2=$(ligne 'python3 -I "$ROOT/scripts/patch-pinctrl-exynos9820.py" "$SRC"')
L3=$(ligne 'corrige_panfrost "$SRC" "$PANFROST" "$WORK" || exit 1')
vrai "build-boot-b1lte.sh : après brcmfmac, avant panfrost (l.$L1 < l.$L2 < l.$L3)" \
	test "${L1:-0}" -lt "${L2:-0}" -a "${L2:-0}" -lt "${L3:-0}"

echo "F. BOOT d'essai de H2a (PERIC=1)"
sed -n '/^# >>> peric$/,/^# <<< peric$/p' "$BB" > "$T/peric.sh"
egal "bloc peric extrait de build-boot-b1lte.sh" 2 "$(grep -c '^controle_dtb_peric() {$\|^choix_peric() {$' "$T/peric.sh")"
# shellcheck source=/dev/null
. "$T/peric.sh"
egal "choix_peric vide, root : 0" 0 "$(choix_peric '' root)"
egal "choix_peric 0, flash : 0" 0 "$(choix_peric 0 flash)"
egal "choix_peric 1, root : 1" 1 "$(choix_peric 1 root)"
faux "choix_peric 1, flash : refusé" choix_peric 1 flash
faux "choix_peric 1, rescue2c : refusé" choix_peric 1 rescue2c
faux "choix_peric 1 sans profil : refusé" choix_peric 1
faux "choix_peric 2, root : refusé" choix_peric 2 root
faux "choix_peric oui, root : refusé" choix_peric oui root
# la ligne qui ajoute le dtsi, telle quelle, et la place des contrôles
INC='[ "$PE" = 0 ] || printf '"'"'#include "exynos9820-beyond1lte-peric.dtsi"\n'"'"' >> "$E/$DTS"'
vrai "build-boot-b1lte.sh : dtsi de H2a inclus seulement avec PE=1" grep -qxF "$INC" "$BB"
for m in 'PE=$(choix_peric "${PERIC:-0}" "$PROFILE") || exit 1' 'controle_dtb_peric "$DTBP" "$PE" "$HO" "$FO" "$BO" "$VO" || exit 1'; do
	vrai "build-boot-b1lte.sh : ${m%% *}…" grep -qxF "$m" "$BB"
done
L4=$(ligne "$INC")
L5=$(ligne '[ "$SW" = 0 ] || printf '"'"'#include "exynos9820-beyond1lte-swreset.dtsi"\n'"'"' >> "$E/$DTS"')
L6=$(ligne 'DTB=$SRC/$KOUT/arch/arm64/boot/dts/exynos/exynos9820-beyond1lte.dtb')
L7=$(ligne 'controle_dtb_peric "$DTBP" "$PE" "$HO" "$FO" "$BO" "$VO" || exit 1')
L8=$(ligne 'echo "=== uniLoader ==="')
vrai "build-boot-b1lte.sh : dtsi après celui de SWRESET (l.$L5 < l.$L4)" test "${L5:-0}" -lt "${L4:-0}"
vrai "build-boot-b1lte.sh : contrôle après le DTB, avant uniLoader (l.$L6 < l.$L7 < l.$L8)" \
	test "${L6:-0}" -lt "${L7:-0}" -a "${L7:-0}" -lt "${L8:-0}"
# DTB du profil root, sans (PE=0) et avec (PE=1) le dtsi de H2a
for pe in 0 1; do
	dts root "$K" "$T/f$pe"
	[ "$pe" = 0 ] || printf '#include "exynos9820-beyond1lte-peric.dtsi"\n' >> "$T/f$pe/exynos9820-beyond1lte.dts"
	if dtb "$T/f$pe"; then ok "root, PERIC=$pe : cpp + dtc"; else ko "root, PERIC=$pe : cpp + dtc"; cat "$T/f$pe"/*.log; continue; fi
	vrai "root, PERIC=$pe : accepté" controle_dtb_peric "$T/f$pe/b.dtb" "$pe"
	faux "root, PERIC=$pe : refusé avec PE=$((1 - pe))" controle_dtb_peric "$T/f$pe/b.dtb" "$((1 - pe))"
done
faux "PE=2 : refusé" controle_dtb_peric "$T/f1/b.dtb" 2
egal "PERIC=1 : PERIC0 okay" okay "$(fdtget -t s "$T/f1/b.dtb" /soc@0/pinctrl@10430000 status)"
egal "PERIC=1 : PERIC1 okay" okay "$(fdtget -t s "$T/f1/b.dtb" /soc@0/pinctrl@10830000 status)"
# PERIC=1 ne change que les deux status : décompilé, le DTB moins ces deux
# lignes est celui de PERIC=0
dtc -q -s -I dtb -O dts "$T/f0/b.dtb" > "$T/f0.dts"
dtc -q -s -I dtb -O dts "$T/f1/b.dtb" > "$T/f1.dts"
egal "PERIC=1 : seuls les deux status changent" "2 2" \
	"$(diff "$T/f0.dts" "$T/f1.dts" | grep -c '^< .*status = "disabled";$') $(diff "$T/f0.dts" "$T/f1.dts" | grep -c '^> .*status = "okay";$')"
egal "PERIC=1 : rien d'autre dans le diff" 4 "$(diff "$T/f0.dts" "$T/f1.dts" | grep -c '^[<>]')"
# piege NOM DTS-EN-PLUS : un nœud ou une propriété ajoutés à la source de
# PERIC=1, puis le contrôle doit refuser
piege() {
	rm -rf "$T/p"; cp -r "$T/f1" "$T/p"
	printf '%s\n' "$2" >> "$T/p/exynos9820-beyond1lte.dts"
	if dtb "$T/p"; then faux "piège : $1 refusé" controle_dtb_peric "$T/p/b.dtb" 1
	else ko "piège : $1 (cpp + dtc)"; cat "$T/p"/*.log; fi
}
piege "consommateur gpio sur gpg0-2" '/ { essai { compatible = "essai"; essai-gpios = <&gpg0 2 0>; }; };'
piege "interruption sur gph0" '/ { essai { compatible = "essai"; interrupt-parent = <&gph0>; interrupts = <3 0>; }; };'
piege "état pinctrl du hub" '&pinctrl_peric1 { spi17-bus { samsung,pins = "gph0-0", "gph0-1", "gph0-2"; samsung,pin-function = <2>; }; };'
piege "pinctrl-0 sur PERIC0" '&pinctrl_peric0 { pinctrl-names = "default"; pinctrl-0 = <&pinctrl_peric0>; };'
piege "horloge sur PERIC1" '&pinctrl_peric1 { clocks = <&pinctrl_peric1>; clock-names = "pclk"; };'
piege "nœud SPI17" '&{/soc@0} { spi@10970000 { compatible = "samsung,exynos850-spi"; reg = <0x10970000 0x100>; }; };'
piege "alias pinctrl6 vers PERIC0" '/ { aliases { pinctrl6 = &pinctrl_peric0; }; };'
piege "banc gph1 retiré" '&pinctrl_peric1 { /delete-node/ gph1-gpio-bank; };'
piege "PERIC1 seul actif" '&pinctrl_peric0 { status = "disabled"; };'

echo "G. fonctions de lecture de la procédure"
PROC=$SRC/docs/procedures/procedure-capteurs.md
sed -n '/^<!-- h2a-lecture:debut -->$/,/^<!-- h2a-lecture:fin -->$/p' "$PROC" | grep -v '^<!--\|^```' > "$T/lire.sh"
vrai "bloc de lecture extrait de procedure-capteurs.md" grep -q '^h2a_lire() {$' "$T/lire.sh"
egal "devmem : seulement « sudo devmem \"\$2\" 32 », une fois" 'sudo devmem "$2" 32' \
	"$(grep -v '^[[:space:]]*#' "$T/lire.sh" | grep -o '[a-z]* *devmem[^)]*' | paste -sd'|')"
faux "aucun gpioget, gpioset, gpiomon, /sys/class/gpio, debugfs ni tee" grep -qE 'gpio(get|set|mon)|/sys/class/gpio|debug|tee' "$T/lire.sh"
# adresses attendues, calculées depuis la table ajoutée (B, contrôleurs 5
# et 6) et les décalages de Samsung (ph l.24-27, 34 ; pa l.52-55, 60-63)
python3 -I - "$T/ml.txt" > "$T/attendu.txt" <<'PY'
import sys
base = {5: 0x10430000, 6: 0x10830000}
a = [0x10402018, 0x10802030, 0x10802094, 0x10802108, 0x1080210c, 0x10821048,
     0x10430b08, 0x10830b08,
     # horloge de l'USI16 (ajout du 2026-12-06) : SAM cmucal-sfr.c
     0x1a240160, 0x1a2401a0, 0x1a2410dc, 0x1a2418cc, 0x1a2418d4, 0x1a2418e4,
     0x1a2410c4, 0x1a2420c8, 0x1a2418b0, 0x108002a0, 0x10801830,
     # USI10 (hsi2c24, S2MPB02) : portes, SW_CONF, mux, diviseur
     0x108020e8, 0x108020ec, 0x10821038, 0x10800260, 0x10801828]
for g in (0x15850000, 0x15850020, 0x15850080):
    a += [g, g + 4, g + 8]
for l in open(sys.argv[1]):
    c, nom, pins, reg, kind, e, f, typ = l.split()
    c = int(c)
    if c not in base:
        continue
    b, reg, e, f, pins = base[c], int(reg, 0), int(e, 0), int(f, 0), int(pins)
    a += [b + reg + o for o in (0, 4, 8, 0xc, 0x10, 0x14)]
    a += [b + 0x700 + e, b + 0x800 + f, b + 0x900 + e, b + 0xa00 + e]
    if pins > 4:
        a.append(b + 0x804 + f)
for x in sorted(a):
    print('%#x' % x)
PY
egal "adresses attendues : 17 bancs × 10 (+14 FLTCON1), 5 portes, SW_CONF, 2 SVC, 9 ALIVE, 11 horloges, 5 USI10" 217 "$(sort -u "$T/attendu.txt" | wc -l)"
# lance NOM [ADRESSE=VALEUR...] : h2a_lire contre un faux devmem (valeurs
# données, 0 sinon) ; lus dans $T/g-NOM.lus, écritures dans .ecr, sortie
# (le nom de la séance est dans _G_SEANCE_ : les fonctions de la procédure
# ont leurs propres variables locales, n, c, a…)
lance() {
	local _G_SEANCE_=$T/g-$1; shift
	(
		declare -A REG=()
		for x; do REG[$((${x%%=*}))]=$((${x#*=})); done
		sudo() { "$@"; }
		devmem() {
			if [ $# -ne 2 ] || [ "$2" != 32 ]; then echo "$*" >> "$_G_SEANCE_.ecr"; return 1; fi
			printf '%#x\n' $(($1)) >> "$_G_SEANCE_.lus"
			printf '0x%08X\n' "${REG[$(($1))]:-0}"
		}
		: > "$_G_SEANCE_.lus"; : > "$_G_SEANCE_.ecr"
		# shellcheck source=/dev/null
		. "$T/lire.sh"
		# dans un if : ni set -e ni code 1 attendu n'arrêtent le test
		if h2a_lire > "$_G_SEANCE_.out" 2>&1; then echo "code 0"; else echo "code $?"; fi >> "$_G_SEANCE_.out"
	)
}
lance zero
egal "tout à 0 : aucune écriture" 0 "$(wc -l < "$T/g-zero.ecr")"
egal "tout à 0 : code 0, sans ARRET" "code 0|0" "$(tail -1 "$T/g-zero.out")|$(grep -c ARRET "$T/g-zero.out" || true)"
if diff "$T/attendu.txt" <(sort -u "$T/g-zero.lus") > "$T/diff-g.txt"; then ok "adresses lues = adresses attendues (table de Samsung)"
else ko "adresses lues différentes des attendues"; head -20 "$T/diff-g.txt"; fi
egal "chaque adresse lue une seule fois" "" "$(sort "$T/g-zero.lus" | uniq -d)"
egal "portes lues avant tout banc" "0x10402018 0x10802030" "$(head -2 "$T/g-zero.lus" | paste -sd' ')"
egal "PERIC0 entièrement lu avant PERIC1" "" \
	"$(awk '/^0x1083/ { p = 1 } p && /^0x1043/' "$T/g-zero.lus")"
lance pend 0x10430910=0x00 0x10430a10=0x04
vrai "gpg0 : EINT en attente non masquée → ARRET" grep -q '^ARRET gpg0 : EINT en attente non masquee (0x4)$' "$T/g-pend.out"
lance pendm 0x10430910=0x04 0x10430a10=0x04
egal "gpg0 : EINT en attente masquée → pas d'arrêt" 0 "$(grep -c ARRET "$T/g-pendm.out" || true)"
lance horsbanc 0x1043090c=0x00 0x10430a0c=0xe0
egal "gpp3 : bits 5 à 7 hors des 5 broches → pas d'arrêt" 0 "$(grep -c ARRET "$T/g-horsbanc.out" || true)"
lance eint 0x108300e0=0x0000f000 0x1083091c=0xf7
vrai "gph0-3 en EINT, non masquée → ARRET" grep -q '^ARRET gph0-3 : fonction EINT (CON 0xf) non masquee$' "$T/g-eint.out"
lance eintm 0x108300e0=0x0000f000 0x1083091c=0xff
egal "gph0-3 en EINT, masquée → pas d'arrêt" 0 "$(grep -c ARRET "$T/g-eintm.out" || true)"
lance svc 0x10830b08=0x41
vrai "SVC de PERIC1 : groupe 8 en service → ARRET" grep -q '^ARRET peric1.svc : groupe 8 en service$' "$T/g-svc.out"
lance porte1 0x10802030=0x00100000
vrai "porte GPIO_PERIC1 fermée → ARRET, code 1" grep -qx 'code 1' "$T/g-porte1.out"
egal "porte GPIO_PERIC1 fermée : rien de PERIC1, de PERIC0 ni d'ALIVE lu" "0x10402018 0x10802030" "$(paste -sd' ' "$T/g-porte1.lus")"
lance porte0 0x10402018=0x00100000
egal "porte GPIO_PERIC0 fermée : seule la porte lue" "0x10402018" "$(paste -sd' ' "$T/g-porte0.lus")"
lance auto 0x10802030=0x10300000
egal "porte GPIO_PERIC1 MANUAL + CG_VAL (ouverte) : lecture complète" "code 0" "$(tail -1 "$T/g-auto.out")"
lance sysreg 0x10802094=0x00100000
vrai "porte SYSREG_PERIC1 fermée : SW_CONF non lu, pas d'arrêt" \
	test "$(grep -c '^0x10821048$\|^0x10821038$' "$T/g-sysreg.lus")" = 0 -a "$(tail -1 "$T/g-sysreg.out")" = "code 0"
egal "tout à 0 : USI16 et USI10 sur OSCCLK, 26 MHz" "USI16_IPCLK_HZ=26000000 USI10_IPCLK_HZ=26000000" "$(grep '_IPCLK_HZ=' "$T/g-zero.out" | paste -sd' ')"
# valeurs des tables de SAM (cmucal-node.c : pll_shared0 M 328 P 4 S 0 ; pll_shared2 400/13/0)
lance horloge 0x1a240160=0x81480400 0x1a2401a0=0x81900d00 0x1a2418cc=1 0x1a2418d4=1 	0x1a2418b0=1 0x108002a0=0x10 0x10801830=3 0x10801828=1
egal "horloge : 2132 MHz / 2 / 2 / 2 / 4 ; USI10 sur OSCCLK / 2" "USI16_IPCLK_HZ=66625000 USI10_IPCLK_HZ=13000000" "$(grep '_IPCLK_HZ=' "$T/g-horloge.out" | paste -sd' ')"
lance horloge2 0x1a240160=0x81480400 0x1a2401a0=0x81900d00 0x1a2410c4=1 0x1a2418e4=1 	0x1a2418b0=0 0x108002a0=0x10 0x10801830=7 0x10800260=0x10 0x10801828=3
egal "horloge : PLL_SHARED2 800 MHz / 2 / 1 / 8 ; USI10 / 4" "USI16_IPCLK_HZ=50000000 USI10_IPCLK_HZ=100000000" "$(grep '_IPCLK_HZ=' "$T/g-horloge2.out" | paste -sd' ')"
lance apll 0x1a2410dc=1 0x108002a0=0x10
vrai "MUX_PLL_SHARED0 sur APLL : USI16 sur IP INCONNU, USI10 sur OSCCLK calculée, code 0" 	test "$(grep -c '^INCONNU USI16' "$T/g-apll.out")" = 1 -a "$(grep -c '^USI16_IPCLK_HZ' "$T/g-apll.out")" = 0 	-a "$(grep -c '^USI10_IPCLK_HZ=26000000$' "$T/g-apll.out")" = 1 -a "$(tail -1 "$T/g-apll.out")" = "code 0"
lance apll2 0x1a2410dc=1 0x1a240100=0x80520100 0x1a2418cc=1 0x1a2418d4=1 0x1a2418b0=1 0x108002a0=0x10 0x10801830=3
egal "MUX_PLL_SHARED0 sur APLL_SHARED0 (M 82 P 1 S 0) : 2132 MHz / 2 / 2 / 2 / 4" "USI16_IPCLK_HZ=66625000" "$(grep '^USI16_IPCLK_HZ=' "$T/g-apll2.out")"
lance gateip 0x1a2420c8=0x00100000
vrai "porte CLKCMU_PERIC1_IP fermée : FERMEE, pas d'arrêt" 	test "$(grep -c '^FERMEE cmu.gate_peric1_ip' "$T/g-gateip.out")" = 1 -a "$(tail -1 "$T/g-gateip.out")" = "code 0"
egal "toutes les séances : aucune écriture" 0 "$(cat "$T"/g-*.ecr | wc -l)"

echo
echo "Bilan : $OK OK, $KO KO, $SAUTE sautés"
[ "$KO" = 0 ]
