#!/bin/bash
# test-socle-applique.sh : essai à vide de scripts/fragment-socle-applique.py
# (le câblage SOCLE dans build-boot-b1lte.sh, demande du shell 1), sur une
# COPIE de build-boot-b1lte.sh. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-14. Dans WSL, quelques secondes.
#
#   bash scripts/test-socle-applique.sh
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
O=${ZT_O:-$HOME/src/b1-build/linux-7.3.7/out-b1}
T=$(mktemp -d) || exit 2
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }
A=$R/scripts/fragment-socle-applique.py
F=$R/scripts/fragment-socle-build-boot.sh
BB=$R/scripts/build-boot-b1lte.sh

# 1. pose, idempotence, syntaxe
cp "$BB" "$T/bb.sh"
if ! grep -q 'TMU110 (décision de x13alx' "$T/bb.sh"; then
	python3 -I "$R/scripts/fragment-tmu110-applique.py" "$T/bb.sh" "$F" || { ko "TMU110 ne se pose pas"; exit 1; }
fi
cp "$T/bb.sh" "$T/avant.sh"
cp "$T/avant.sh" "$T/sans110.sh"; sed -i '/TMU110 (décision de x13alx/d' "$T/sans110.sh"
python3 -I "$A" "$T/sans110.sh" "$F" 2>/dev/null && ko "sans TMU110 : posé quand même" || ok "sans TMU110 : refusé (fragment-tmu110-applique.py d'abord)"
if python3 -I "$A" "$T/bb.sh" "$F" && cp "$T/bb.sh" "$T/bb1.sh" && python3 -I "$A" "$T/bb.sh" "$F" &&
	cmp -s "$T/bb.sh" "$T/bb1.sh" && bash -n "$T/bb.sh"; then
	ok "posé sur une copie de build-boot, idempotent, bash -n"
else
	ko "pose"; exit 1
fi
r=$(diff "$T/avant.sh" "$T/bb.sh" | grep '^<' | tr -d '\t')
[ "$r" = '< [ "$(fdtget -l "$b" $z 2>/dev/null)" = trips ] ||' ] &&
	ok "une seule ligne remplacée (la condition « trips » de controle_dtb_tmu) ; tout le reste ajouté ($(diff "$T/avant.sh" "$T/bb.sh" | grep -c '^>') lignes)" ||
	ko "lignes retirées : $r"
cp "$T/avant.sh" "$T/faux.sh"; sed -i 's/^cfg --set-str CMDLINE "\$CMDLINE"$/cfg --set-str CMDLINE "$CMDLINE" # change/' "$T/faux.sh"
cp "$T/faux.sh" "$T/faux0.sh"
python3 -I "$A" "$T/faux.sh" "$F" 2>/dev/null; rc=$?
[ $rc != 0 ] && cmp -s "$T/faux.sh" "$T/faux0.sh" && ok "une ancre absente : refus, rien écrit" || ko "ancre absente : code $rc"

# 2. les lignes posées
chk() { grep -qF -- "$2" "$T/bb.sh" && ok "$1" || ko "$1 : « $2 » absent"; }
chk "choix : SO=\$(choix_socle …)" 'SO=$(choix_socle "${SOCLE:-0}" "$PROFILE") || exit 1'
chk "choix : SOCLE=1 exige TMU=1" 'SOCLE=1 : demande TMU=1'
chk "choix : la caméra exige SOCLE=1" 'CAM=1 ou CAM06=1 : demande SOCLE=1'
for p in patch-acpm-exynos9820.py patch-clk-exynos9820-ztos.py patch-sec-s2mps19.py patch-rtc-s5m-s2mps19.py; do chk "correctif $p" "scripts/$p"; done
chk "arbre : socle" 'exynos9820-beyond1lte-socle.dtsi'
chk "arbre : fréquences avec TMU=1" '[ "$SO" = 0 ] || [ "$TM" = 0 ] || printf '"'"'#include "exynos9820-beyond1lte-dvfs.dtsi"'
chk "configuration : pilote d'horloges" 'cfg --enable ZTOS_EXYNOS9820_CLK'
chk "configuration : cpufreq" 'cfg --enable CPU_FREQ --enable CPU_FREQ_GOV_SCHEDUTIL'
chk "ligne de commande : regulator_ignore_unused" 'CMDLINE="$CMDLINE regulator_ignore_unused"'
chk "modules : SOCLE_MODS dans ROOT_MODS" 'ROOT_MODS="$ROOT_MODS $SOCLE_MODS"'
for c in controle_config_socle controle_cmdline_socle 'controle_dtb_socle "$DTB"' 'controle_dtb_dvfs "$DTB" "$SO" "$TM"'; do chk "contrôle $c" "$c"; done
# l'ordre : le choix après celui du TMU et de la caméra, les contrôles après le DTB
l() { grep -nF -- "$1" "$T/bb.sh" | head -n1 | cut -d: -f1; }
[ "$(l 'SO=$(choix_socle')" -gt "$(l 'CU=$(choix_cam06')" ] && [ "$(l 'SO=$(choix_socle')" -gt "$(l 'TM=$(choix_tmu')" ] &&
	[ "$(l 'cfg --enable ZTOS_EXYNOS9820_CLK')" -gt "$(l 'cfg --disable CPU_FREQ')" ] &&
	[ "$(l 'controle_dtb_socle "$DTB"')" -gt "$(l 'controle_dtb_tmu110 "$DTB"')" ] &&
	ok "ordre : choix après TMU et caméra ; cpufreq après « --disable CPU_FREQ » ; contrôles après le DTB" || ko "ordre"
# l'initramfs n'a pas les modules du socle
grep -nE 'ALL_MODS=.*SOCLE_MODS|zboot.*SOCLE_MODS' "$T/bb.sh" && ko "SOCLE_MODS dans l'initramfs" || ok "SOCLE_MODS jamais dans l'initramfs"

# 3. les fonctions, et controle_dtb_tmu assoupli, sur de vrais arbres
sed -n '/^# >>> socle$/,/^# <<< socle$/p' "$T/bb.sh" > "$T/socle.sh"
sed -n '/^# >>> tmu$/,/^# <<< tmu$/p' "$T/bb.sh" > "$T/tmu.sh"
( . "$T/socle.sh"; [ "$(choix_socle "" root)" = 0 ] && [ "$(choix_socle 1 root)" = 1 ] && ! choix_socle 1 recovery >/dev/null 2>&1 ) &&
	ok "fonctions du socle dans build-boot : choix_socle (0 par défaut, root seulement)" || ko "choix_socle"
if [ -x "$O/scripts/dtc/dtc" ]; then
	D=$T/dt; mkdir -p "$D/inc/dt-bindings/clock"
	cp "$R"/kernel/beyond1lte/*.dts "$R"/kernel/beyond1lte/*.dtsi "$D/"
	cp "$R/kernel/beyond1lte/clk/samsung,exynos9820-ztos.h" "$D/inc/dt-bindings/clock/"
	cp "$D/exynos9820-beyond1lte.dts" "$D/base.dts"
	arbre() { local n=$1 f; shift; cp "$D/base.dts" "$D/$n.dts"
		for f in "$@"; do printf '#include "exynos9820-beyond1lte-%s.dtsi"\n' "$f" >> "$D/$n.dts"; done
		( cd "$D" && cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I inc -I "$K/include" -I "$K/scripts/dtc/include-prefixes" \
			"$n.dts" > "$n.pre.dts" && "$O/scripts/dtc/dtc" -q -I dts -O dtb -o "$n.dtb" "$n.pre.dts" ) > "$T/d-$n" 2>&1; }
	if arbre s1 rtc max77705 tmu gpu socle dvfs && arbre s0 rtc max77705 tmu gpu; then
		export DTC=$O/scripts/dtc/dtc
		( . "$T/tmu.sh"; . "$T/socle.sh"
		  SO=1 controle_dtb_tmu "$D/s1.dtb" 1 && SO=1 controle_dtb_socle "$D/s1.dtb" 1 && controle_dtb_dvfs "$D/s1.dtb" 1 1 ) 2>"$T/e1" &&
			ok "SOCLE=1 : controle_dtb_tmu admet les cooling-maps de big, mid, g3d ; controle_dtb_socle et controle_dtb_dvfs acceptent" ||
			ko "SOCLE=1 : $(head -n 2 "$T/e1")"
		( . "$T/tmu.sh"; SO=0 controle_dtb_tmu "$D/s1.dtb" 1 ) 2>/dev/null && ko "SOCLE=0 : cooling-maps acceptées" ||
			ok "SOCLE=0 : controle_dtb_tmu refuse toujours une cooling-map"
		( . "$T/tmu.sh"; . "$T/socle.sh"; controle_dtb_tmu "$D/s0.dtb" 1 && controle_dtb_socle "$D/s0.dtb" 0 && controle_dtb_dvfs "$D/s0.dtb" 0 1 ) 2>/dev/null &&
			ok "SOCLE=0 : l'arbre d'aujourd'hui passe les trois contrôles" || ko "SOCLE=0 : arbre d'aujourd'hui refusé"
	else
		ko "arbres : $(head -n 3 "$T"/d-s1 "$T"/d-s0 2>/dev/null)"
	fi
else
	echo "    (arbres non essayés : $O absent)"
fi

echo "test-socle-applique : $OK OK, $KO KO"
[ "$KO" = 0 ]
