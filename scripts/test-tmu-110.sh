#!/bin/bash
# test-tmu-110.sh : essai à vide du point critique du TMU à 110 °C (question
# Q10, docs/versions/06-socle.md section 24), derrière TMU110=0|1 ; décision
# de x13alx du 2026-12-14 : 110 °C, défaut 1 avec TMU=1 (0 sans TMU).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-14. Dans WSL, quelques secondes.
#
#   bash scripts/test-tmu-110.sh
#
# Contrôles : choix_tmu110 ; arbre compilé avec TMU=1 sans (TMU110=0) et avec
# (TMU110=1) le fichier exynos9820-beyond1lte-tmu-110.dtsi ; TMU110=0 rend
# l'arbre d'aujourd'hui à l'octet près ; controle_dtb_tmu110 avec des fautes ;
# 110 °C sous l'arrêt matériel le plus bas (scripts/sim-tmu-seuils.sh).
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
O=${ZT_O:-$HOME/src/b1-build/linux-7.3.7/out-b1}
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }
[ -x "$O/scripts/dtc/dtc" ] || { echo "arbre construit ($O) absent"; exit 2; }
. "$R/scripts/fragment-socle-build-boot.sh"
export DTC=$O/scripts/dtc/dtc

[ "$(choix_tmu110 "" 1)" = 1 ] && [ "$(choix_tmu110 "" 0)" = 0 ] && [ "$(choix_tmu110 "" "")" = 0 ] &&
	[ "$(choix_tmu110 0 1)" = 0 ] && [ "$(choix_tmu110 0 0)" = 0 ] && [ "$(choix_tmu110 1 1)" = 1 ] &&
	! choix_tmu110 1 0 >/dev/null 2>&1 && ! choix_tmu110 2 1 >/dev/null 2>&1 && ! choix_tmu110 oui 1 >/dev/null 2>&1 &&
	ok "choix_tmu110 : défaut 1 avec TMU=1 (décision de x13alx), 0 sans TMU ; 0 explicite garde 115 °C ; 1 sans TMU et le reste refusés" || ko "choix_tmu110"
[ "$(critique_tmu110 0)" = 115000 ] && [ "$(critique_tmu110 1)" = 110000 ] && [ "$(critique_tmu110 "")" = 115000 ] &&
	ok "critique_tmu110 : 115000 par défaut, 110000 avec TMU110=1" || ko "critique_tmu110"

D=$T/dt; mkdir -p "$D/inc/dt-bindings/clock"
cp "$R"/kernel/beyond1lte/*.dts "$R"/kernel/beyond1lte/*.dtsi "$D/"
cp "$R/kernel/beyond1lte/clk/samsung,exynos9820-ztos.h" "$D/inc/dt-bindings/clock/"
cp "$D/exynos9820-beyond1lte.dts" "$D/base.dts"
arbre() {	# arbre NOM FICHIERS…
	local n=$1 f; shift
	cp "$D/base.dts" "$D/$n.dts"
	for f in "$@"; do printf '#include "exynos9820-beyond1lte-%s.dtsi"\n' "$f" >> "$D/$n.dts"; done
	( cd "$D" && cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I inc -I "$K/include" -I "$K/scripts/dtc/include-prefixes" \
		"$n.dts" > "$n.pre.dts" && "$DTC" -I dts -O dtb -o "$n.dtb" "$n.pre.dts" ) > "$T/d-$n" 2>&1
	[ -f "$D/$n.dtb" ]
}
if arbre t0 rtc max77705 tmu && arbre t1 rtc max77705 tmu tmu-110 && arbre sans rtc max77705; then
	ok "arbres compilés : TMU sans et avec le fichier 110 °C, et sans TMU"
	grep -iE 'critique|thermal' "$T/d-t1" && ko "dtc : avertissement sur les zones" || ok "dtc : aucun avertissement sur les zones"
	controle_dtb_tmu110 "$D/t0.dtb" 0 1 && controle_dtb_tmu110 "$D/t1.dtb" 1 1 && controle_dtb_tmu110 "$D/sans.dtb" 0 0 &&
		ok "controle_dtb_tmu110 : 115 °C (TMU110=0), 110 °C (TMU110=1), sans TMU : acceptés" || ko "controle_dtb_tmu110 refuse un arbre juste"
	! controle_dtb_tmu110 "$D/t0.dtb" 1 1 2>/dev/null && ! controle_dtb_tmu110 "$D/t1.dtb" 0 1 2>/dev/null && ! controle_dtb_tmu110 "$D/sans.dtb" 1 0 2>/dev/null &&
		ok "controle_dtb_tmu110 : valeur inverse refusée ; TMU110=1 sans TMU refusé" || ko "controle_dtb_tmu110 accepte un arbre faux"
	# TMU110=0 : l'arbre d'aujourd'hui, à l'octet près (le fichier 110 n'est pas inclus ; les étiquettes ne changent rien)
	sed 's/^\(\t*\)[a-z0-9]*_critique: /\1/' "$D/exynos9820-beyond1lte-tmu.dtsi" > "$D/tmu-sans-etiquette.dtsi"
	cp "$D/base.dts" "$D/r.dts"; printf '#include "exynos9820-beyond1lte-rtc.dtsi"\n#include "exynos9820-beyond1lte-max77705.dtsi"\n#include "tmu-sans-etiquette.dtsi"\n' >> "$D/r.dts"
	( cd "$D" && cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I inc -I "$K/include" -I "$K/scripts/dtc/include-prefixes" r.dts > r.pre.dts &&
	  "$DTC" -I dts -O dtb -o r.dtb r.pre.dts ) > "$T/d-r" 2>&1
	cmp -s "$D/r.dtb" "$D/t0.dtb" && ok "TMU110=0 : DTB identique à l'octet à celui sans étiquettes (l'arbre d'avant la décision)" || ko "TMU110=0 change le DTB"
	n=$(diff <("$DTC" -q -I dtb -O dts "$D/t0.dtb") <("$DTC" -q -I dtb -O dts "$D/t1.dtb") | grep -c '^>')
	[ "$n" = 5 ] && [ "$(diff <("$DTC" -q -I dtb -O dts "$D/t0.dtb") <("$DTC" -q -I dtb -O dts "$D/t1.dtb") | grep '^>' | sort -u | tr -d '\t ')" = ">temperature=<0x1adb0>;" ] &&
		ok "TMU110=1 : cinq lignes changent, toutes « temperature = 110000 » (0x1adb0) ; rien d'autre" || ko "TMU110=1 : $n ligne(s) changée(s)"
	# le défaut de la construction (TMU=1, TMU110 non donné) : le fichier 110 inclus
	d=$(choix_tmu110 "" 1)
	[ "$d" = 1 ] && controle_dtb_tmu110 "$D/t1.dtb" "$d" 1 && ! controle_dtb_tmu110 "$D/t0.dtb" "$d" 1 2>/dev/null &&
		ok "défaut (TMU=1, TMU110 vide) : 110 °C exigé, l'arbre à 115 °C refusé" || ko "défaut de la construction"
	faute() {	# faute NOM NŒUD PROPRIÉTÉ VALEUR
		cp "$D/t1.dtb" "$D/f.dtb"
		fdtput -t u "$D/f.dtb" "$2" "$3" "$4" || { ko "faute $1 : fdtput"; return; }
		controle_dtb_tmu110 "$D/f.dtb" 1 1 2>/dev/null && ko "faute « $1 » acceptée" || ok "faute « $1 » refusée"
	}
	faute "BIG resté à 115 °C" /thermal-zones/big-thermal/trips/big-critique temperature 115000
	faute "G3D à 105 °C" /thermal-zones/g3d-thermal/trips/g3d-critique temperature 105000
	faute "hystérésis de l'ISP à 2 °C" /thermal-zones/isp-thermal/trips/isp-critique hysteresis 2000
	faute "passif de MID à 112 °C (au-dessus du critique)" /thermal-zones/mid-thermal/trips/mid-passif temperature 112000
	# le fragment posé sur une copie de build-boot-b1lte.sh (fichier du shell 1) :
	# son controle_dtb_tmu suit T110, ses bancs sans T110 gardent 115 °C
	cp "$R/scripts/build-boot-b1lte.sh" "$T/bb.sh"
	if python3 -I "$R/scripts/fragment-tmu110-applique.py" "$T/bb.sh" "$R/scripts/fragment-socle-build-boot.sh" &&
		cp "$T/bb.sh" "$T/bb1.sh" && python3 -I "$R/scripts/fragment-tmu110-applique.py" "$T/bb.sh" "$R/scripts/fragment-socle-build-boot.sh" &&
		cmp -s "$T/bb.sh" "$T/bb1.sh" && bash -n "$T/bb.sh"; then
		ok "fragment-tmu110-applique : posé sur une copie de build-boot, idempotent, bash -n"
		if grep -q 'TMU110 (décision de x13alx' "$R/scripts/build-boot-b1lte.sh"; then
			# déjà posé par le shell 1 (remarque du shell 1, 06-s01-pret.md) : l'applicateur ne change rien
			cmp -s "$R/scripts/build-boot-b1lte.sh" "$T/bb.sh" &&
				ok "build-boot : TMU110 déjà posé, l'applicateur ne change rien" || ko "build-boot déjà posé : l'applicateur le change encore"
		else
			[ "$(diff "$R/scripts/build-boot-b1lte.sh" "$T/bb.sh" | grep -c '^<')" = 2 ] &&
				ok "build-boot : deux lignes seulement remplacées (la valeur critique et son message), le reste ajouté" || ko "build-boot : lignes retirées"
		fi
		sed -n '/^# >>> tmu$/,/^# <<< tmu$/p' "$T/bb.sh" > "$T/tmu.sh"
		( . "$T/tmu.sh"; T110=1 controle_dtb_tmu "$D/t1.dtb" 1 && T110=1 controle_dtb_tmu110 "$D/t1.dtb" 1 1 && ! T110=1 controle_dtb_tmu "$D/t0.dtb" 1 2>/dev/null &&
		  controle_dtb_tmu "$D/t0.dtb" 1 && ! controle_dtb_tmu "$D/t1.dtb" 1 2>/dev/null && [ "$(choix_tmu110 "" 1)" = 1 ] ) &&
			ok "controle_dtb_tmu de build-boot corrigé : 110 °C avec T110=1 ; sans T110 (bancs existants), 115 °C comme avant" || ko "controle_dtb_tmu corrigé"
		grep -q '^T110=$(choix_tmu110 "${TMU110-}" "$TM") || exit 1$' "$T/bb.sh" &&
			grep -q '^\[ "$T110" = 0 \] || printf .#include "exynos9820-beyond1lte-tmu-110.dtsi"' "$T/bb.sh" &&
			grep -q '^DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_tmu110 "$DTB" "$T110" "$TM" || exit 1$' "$T/bb.sh" &&
			ok "build-boot corrigé : choix, inclusion, contrôle du DTB" || ko "build-boot corrigé : une ligne manque"
	else
		ko "fragment-tmu110-applique ne se pose pas sur build-boot"
	fi
else
	ko "arbres : $(head -n 5 "$T"/d-t0 "$T"/d-t1 "$T"/d-sans 2>/dev/null)"
fi
# 110 °C sous l'arrêt matériel calculé sur le relevé
s=$(bash "$R/scripts/sim-tmu-seuils.sh" 2>&1)
grep -q 'OK  un point critique du noyau à 110 °C passerait avant l.arrêt matériel partout (113.1 °C)' <<<"$s" &&
	ok "sim-tmu-seuils : 110 °C passe avant l'arrêt matériel le plus bas (113,1 °C)" || ko "sim-tmu-seuils : $(tail -n 3 <<<"$s")"
grep -q 'include "exynos9820-beyond1lte-tmu-110.dtsi"' "$R/scripts/fragment-socle-build-boot.sh" &&
	grep -q 'T110=$(choix_tmu110 "${TMU110-}" "$TM")' "$R/scripts/fragment-socle-build-boot.sh" && ! grep -q 'TMU110:-0' "$R/scripts/fragment-socle-build-boot.sh" &&
	ok "fragment : point 11 (TMU110 vide = défaut 1 avec TMU=1)" || ko "fragment : point 11"

echo "test-tmu-110 : $OK OK, $KO KO"
[ "$KO" = 0 ]
