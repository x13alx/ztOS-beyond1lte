#!/bin/bash
# test-socle-s6.sh : essai à vide de la marche S6 du socle, les fréquences
# des cœurs par l'ACPM (docs/versions/06-socle.md, section 19). Écrit pour
# ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14. Dans WSL.
#
#   bash scripts/test-socle-s6.sh [--no-build]
#
# Sur des COPIES des sources de Linux 7.3.7 (~/src/linux-7.3.7, jamais
# modifié) et contre l'arbre construit ~/src/b1-build/linux-7.3.7/out-b1 (lu
# seulement). Variables : ZT_K (sources), ZT_O (arbre construit).
#   1. le correctif ACPM, seconde partie : posé, idempotent, posé aussi sur un
#      arbre qui n'a que la première ; la voie du Pixel 6 n'est pas touchée ;
#   2. le pilote lu : aucune écriture ailleurs que la demande à l'ACPM ;
#   3. compilation W=1 du cœur ACPM corrigé et du pilote (sauf --no-build) ;
#   4. l'arbre complet avec le fichier dvfs ; controle_dtb_dvfs du fragment,
#      rejoué avec des fautes ; controle_config_socle ;
#   5. la pièce dvfs de zsocle-b1lte et la liste noire.
# La simulation des messages : scripts/sim-socle-w8.sh.
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
O=${ZT_O:-$HOME/src/b1-build/linux-7.3.7/out-b1}
BUILD=1; [ "${1:-}" = --no-build ] && BUILD=0
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }
[ -d "$K/drivers/firmware/samsung" ] && [ -x "$O/scripts/dtc/dtc" ] || { echo "sources ($K) ou arbre construit ($O) absents"; exit 2; }
CC="make -s -C $O ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- W=1"
P=$R/scripts/patch-acpm-exynos9820.py
F=drivers/firmware/samsung
PIL=$R/kernel/beyond1lte/cpufreq/zt_cpufreq_exynos9820.c

# 1. correctif
A=$T/acpm; mkdir -p "$A/$F"; cp "$K/$F"/*.[ch] "$A/$F/"
python3 -I "$P" "$A" && ( cd "$A/$F" && sha256sum exynos-acpm.c exynos-acpm-dvfs.c exynos-acpm-dvfs.h exynos-acpm-pmic.c exynos-acpm-pmic.h > "$T/s1" ) &&
	python3 -I "$P" "$A" && ( cd "$A/$F" && sha256sum -c --quiet "$T/s1" ) &&
	ok "correctif ACPM : posé, idempotent sur les trois fichiers" || ko "correctif ACPM"
n=0; for f in exynos-acpm.c exynos-acpm-dvfs.c exynos-acpm-dvfs.h; do grep -q 'ztos beyond1lte: Exynos 9820 DVFS' "$A/$F/$f" && n=$((n + 1)); done
[ $n = 3 ] && ok "marque « Exynos 9820 DVFS » dans les trois fichiers" || ko "marque DVFS : $n fichier(s)"
n=0; for f in exynos-acpm.c exynos-acpm-pmic.c exynos-acpm-pmic.h; do grep -q 'ztos beyond1lte: Exynos 9820 PMIC' "$A/$F/$f" && n=$((n + 1)); done
[ $n = 3 ] && ok "marque « Exynos 9820 PMIC » dans les trois fichiers" || ko "marque PMIC : $n fichier(s)"
for f in exynos-acpm-dvfs.c exynos-acpm-dvfs.h; do
	[ "$(diff "$K/$F/$f" "$A/$F/$f" | grep -c '^<')" = 0 ] || ko "$f : une ligne de 7.3.7 retirée"
done
[ "$(diff "$K/$F/exynos-acpm.c" "$A/$F/exynos-acpm.c" | grep '^<' | tr -d '\t')" = "< acpm->handle.ops = &exynos_acpm_driver_ops;" ] &&
	ok "7.3.7 : rien de retiré, une seule ligne remplacée (handle.ops)" || ko "lignes retirées de exynos-acpm.c"
# un arbre qui n'a que la première partie (S1) : la seconde se pose
B=$T/s1seul; mkdir -p "$B/$F"; cp "$K/$F"/*.[ch] "$B/$F/"
sed "/^apply(base \/ 'exynos-acpm-dvfs/d; /^apply(path, DVFS_CORE/d; /^apply(base \/ 'exynos-acpm-pmic/d; /^apply(path, PMIC_CORE/d" "$P" > "$T/p-s1.py"
python3 -I "$T/p-s1.py" "$B" && ! grep -q 'Exynos 9820 DVFS' "$B/$F/exynos-acpm.c" && grep -q 'Exynos 9820 ACPM' "$B/$F/exynos-acpm.c" &&
	python3 -I "$P" "$B" && cmp -s "$A/$F/exynos-acpm.c" "$B/$F/exynos-acpm.c" && cmp -s "$A/$F/exynos-acpm-dvfs.c" "$B/$F/exynos-acpm-dvfs.c" &&
	ok "arbre déjà corrigé pour S1 : la seconde partie se pose, même résultat" || ko "seconde partie sur un arbre S1"
# le message du 9820 : mot 3 à 0 ; celui du Pixel 6 inchangé
fn=$(sed -n '/^int acpm_dvfs_set_rate_exynos9820/,/^}/p' "$A/$F/exynos-acpm-dvfs.c")
grep -q 'cmd\[3\] = 0;' <<<"$fn" && ! grep -q 'ktime' <<<"$fn" && grep -q 'ACPM_DVFS_FREQ_REQ' <<<"$fn" &&
	ok "set_rate du 9820 : FREQ_REQ, mot 3 = 0, pas d'heure du noyau" || ko "set_rate du 9820"
sed -n '/^unsigned long acpm_dvfs_get_rate_exynos9820/,/^}/p' "$A/$F/exynos-acpm-dvfs.c" | grep -q 'acpm_do_xfer' &&
	ko "get_rate du 9820 envoie un message (FREQ_GET)" || ok "get_rate du 9820 : n'envoie rien"
sed -n '/^static const struct acpm_match_data acpm_gs101/,/^};/p' "$A/$F/exynos-acpm.c" | grep -q '\.ops' &&
	ko "le Pixel 6 (gs101) a reçu une table d'opérations" || ok "gs101 : pas de table propre, la voie de 7.3.7 inchangée"
sed -n '/^static const struct acpm_match_data acpm_exynos9820/,/^};/p' "$A/$F/exynos-acpm.c" | grep -q '\.ops = &exynos9820_acpm_driver_ops' &&
	ok "9820 : sa table d'opérations" || ko "9820 : table d'opérations absente"
# la table du 9820 : TMU et PMIC en bloc comme la table commune ; lecture,
# écriture et mise à jour PMIC : les variantes du 9820 (mot 3 à 0, 3e partie)
t1=$(sed -n '/^static const struct acpm_ops exynos_acpm_driver_ops/,/^};/p' "$A/$F/exynos-acpm.c" | grep -E '^\s*\.[a-z_]+ = ' | grep -v '_rate' | sed 's/_reg,$/_reg_exynos9820,/' | sort)
t2=$(sed -n '/^static const struct acpm_ops exynos9820_acpm_driver_ops/,/^};/p' "$A/$F/exynos-acpm.c" | grep -E '^\s*\.[a-z_]+ = ' | grep -v '_rate' | sort)
[ -n "$t1" ] && [ "$t1" = "$t2" ] && [ "$(grep -c '_reg_exynos9820,' <<<"$t2")" = 3 ] &&
	ok "table du 9820 : TMU et PMIC en bloc communs ; lecture, écriture, mise à jour PMIC du 9820 ($(wc -l <<<"$t1") opérations)" || ko "table du 9820 : $t2"
for f in read write update; do
	sed -n "/^int acpm_pmic_${f}_reg_exynos9820/,/^}/p" "$A/$F/exynos-acpm-pmic.c" | grep -q 'acpm_pmic_xfer_exynos9820' || ko "pmic $f du 9820"
done
sed -n '/^static int acpm_pmic_xfer_exynos9820/,/^}/p' "$A/$F/exynos-acpm-pmic.c" | grep -q 'cmd\[3\] = 0;' && [ "$(diff "$K/$F/exynos-acpm-pmic.c" "$A/$F/exynos-acpm-pmic.c" | grep -c '^<')" = 0 ] &&
	ok "PMIC du 9820 : mot 3 = 0 dans lecture, écriture, mise à jour ; rien de retiré de exynos-acpm-pmic.c" || ko "PMIC du 9820 : mot 3"
V=$T/vide; mkdir -p "$V/$F"; for f in exynos-acpm.c exynos-acpm-dvfs.c exynos-acpm-dvfs.h; do echo rien > "$V/$F/$f"; done
python3 -I "$P" "$V" 2>/dev/null && ko "correctif sur un arbre étranger : accepté" || ok "correctif sur un arbre étranger : refusé"

# 2. le pilote, lu
! grep -nE '\b(writel|writeb|writew|iowrite|regmap_|clk_set_rate|regulator_)' "$PIL" && ok "pilote : aucun writel, aucune horloge réglée, aucun régulateur" || ko "pilote : une écriture directe"
code=$(grep -vE '^[[:space:]]*(/\*| \*)' "$PIL")	# sans les commentaires
[ "$(grep -c 'dvfs\.set_rate' <<<"$code")" = 1 ] && ! grep -qE 'dvfs\.get_rate|SET_INIT|MARGIN|FREQ_GET' <<<"$code" &&
	ok "pilote : une seule voie d'écriture (dvfs.set_rate), ni get_rate, ni SET_INIT_FREQ, ni MARGIN_REQ dans le code" || ko "pilote : voies d'écriture"
grep -q '^static bool ecrire;$' "$PIL" && grep -q 'module_param_cb(ecrire, &zt_ecrire_ops, &ecrire, 0644);' "$PIL" &&
	grep -q 'zt_resync();' "$PIL" &&
	sed -n '/^static int zt_target_index/,/^}/p' "$PIL" | awk '/if \(!READ_ONCE\(ecrire\)\)/ {a=NR} /return zt_envoyer\(c, khz\)/ {b=NR} END {exit !(a && b && a < b)}' &&
	ok "pilote : ecrire=0 par défaut (modifiable par root pour la séance, niveau simulé envoyé au passage à 1), testé avant la demande" || ko "pilote : paramètre ecrire"
grep -q 'CPUFREQ_NEED_INITIAL_FREQ_CHECK' "$PIL" && ko "pilote : CPUFREQ_NEED_INITIAL_FREQ_CHECK (une demande à l'enregistrement)" || ok "pilote : pas de vérification initiale qui ferait une demande"
grep -q '\.flags		= CPUFREQ_IS_COOLING_DEV,' "$PIL" && grep -q '\.set_boost	= cpufreq_boost_set_sw,' "$PIL" &&
	ok "pilote : refroidisseur du noyau, boost natif" || ko "pilote : drapeaux"
# le pilote du G3D (S6 bis, 06-socle.md section 23)
G3=$R/kernel/beyond1lte/cpufreq/zt_g3d_exynos9820.c
code=$(grep -vE '^[[:space:]]*(/\*| \*)' "$G3")
! grep -qE '\b(writel|writeb|iowrite|regmap_|regulator_)' <<<"$code" && [ "$(grep -c 'dvfs\.set_rate' <<<"$code")" = 2 ] &&
	[ "$(awk '/^static int zt_g3d_ecrire_set/,/^}/' "$G3" | grep -c 'dvfs\.set_rate')" = 1 ] &&
	! grep -qE 'dvfs\.get_rate|SET_INIT|MARGIN|FREQ_GET|assigned-clock' <<<"$code" &&
	ok "pilote G3D : aucune écriture directe, dvfs.set_rate seulement (la demande et la resynchronisation au passage à ecrire=1), ni FREQ_GET ni SET_INIT_FREQ" || ko "pilote G3D : voies d'écriture"
grep -q '^static bool ecrire;$' "$G3" && grep -q 'module_param_cb(ecrire, &zt_g3d_ecrire_ops, &ecrire, 0644);' "$G3" &&
	grep -q '__module_get(THIS_MODULE);' "$G3" &&
	awk '/^static int zt_g3d_set_rate/,/^}/' "$G3" | awk '/if \(!READ_ONCE\(ecrire\)\)/ {a=NR} /dvfs.set_rate/ {b=NR} END {exit !(a && b && a < b)}' &&
	ok "pilote G3D : ecrire=0 par défaut, testé avant la demande ; module tenu une fois branché au GPU (pas de rmmod sous panfrost)" || ko "pilote G3D : ecrire"
[ "$(grep -c 'of_changeset_\(add_prop_u32\|remove_property\)(&g->cs, g->gpu' "$G3")" = 3 ] && grep -q 'of_changeset_revert(&g->cs)' "$G3" &&
	grep -q 'bound = !!gpdev->dev.driver;' "$G3" &&
	ok "pilote G3D : changeset sur le seul nœud du GPU (clocks, operating-points-v2), refusé si panfrost est lié, annulé au retrait" || ko "pilote G3D : changeset"
grep -q 'opp-microvolt' "$G3" && grep -q 'zt_dvfs_index(&g->lv, hz / HZ_PER_KHZ) < 0' "$G3" &&
	ok "pilote G3D : chaque OPP vérifiée contre la table du micrologiciel, aucune tension admise" || ko "pilote G3D : contrôle des OPP"
grep -q '^obj-m += zt_cpufreq_exynos9820.o zt_g3d_exynos9820.o$' "$R/kernel/beyond1lte/cpufreq/Kbuild" && ok "Kbuild : deux modules hors arbre (cœurs, G3D)" || ko "Kbuild"

# 3. compilation
if [ "$BUILD" = 1 ]; then
	( cd "$A/$F" && printf 'obj-m += zacpm-essai.o\nzacpm-essai-y := exynos-acpm.o exynos-acpm-pmic.o exynos-acpm-dvfs.o exynos-acpm-tmu.o\nccflags-y += -I$(src)\n' > Kbuild &&
	  $CC M="$PWD" -j"$(nproc)" modules ) > "$T/b1" 2>&1
	[ -f "$A/$F/zacpm-essai.ko" ] && ! grep -q 'warning:' "$T/b1" && ok "cœur ACPM corrigé : compilé, W=1, sans avertissement" || { ko "ACPM : compilation"; head -n 20 "$T/b1"; }
	D=$T/cf; mkdir -p "$D"; cp "$R"/kernel/beyond1lte/cpufreq/* "$D/"
	( cd "$D" && $CC M="$PWD" zt_cpufreq_exynos9820.o zt_g3d_exynos9820.o ) > "$T/b2" 2>&1
	[ -f "$D/zt_cpufreq_exynos9820.o" ] && [ -f "$D/zt_g3d_exynos9820.o" ] && ! grep -q 'warning:' "$T/b2" &&
		ok "pilotes cpufreq et G3D : compilés, W=1, sans avertissement" || { ko "pilotes : compilation"; head -n 20 "$T/b2"; }
fi

# 4. arbre et fragment
D=$T/dt; mkdir -p "$D/inc/dt-bindings/clock"
cp "$R"/kernel/beyond1lte/*.dts "$R"/kernel/beyond1lte/*.dtsi "$D/"
cp "$R/kernel/beyond1lte/clk/samsung,exynos9820-ztos.h" "$D/inc/dt-bindings/clock/"
cp "$D/exynos9820-beyond1lte.dts" "$D/base.dts"
arbre() {	# arbre NOM FICHIERS… : compile base + les .dtsi nommés
	local n=$1 f; shift
	cp "$D/base.dts" "$D/$n.dts"
	for f in "$@"; do printf '#include "exynos9820-beyond1lte-%s.dtsi"\n' "$f" >> "$D/$n.dts"; done
	( cd "$D" && cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I inc -I "$K/include" -I "$K/scripts/dtc/include-prefixes" \
		"$n.dts" > "$n.pre.dts" && "$O/scripts/dtc/dtc" -I dts -O dtb -o "$n.dtb" "$n.pre.dts" ) > "$T/d-$n" 2>&1
	[ -f "$D/$n.dtb" ]
}
. "$R/scripts/fragment-socle-build-boot.sh"
export DTC=$O/scripts/dtc/dtc
if arbre s6 rtc max77705 tmu gpu socle dvfs && arbre s5 rtc max77705 tmu gpu socle && arbre s0 rtc max77705 tmu gpu; then
	ok "arbre matériel compilé avec le fichier dvfs"
	grep -iE 'dvfs|cooling|thermal' "$T/d-s6" && ko "dtc : avertissement sur un nœud de S6" || ok "dtc : aucun avertissement sur les nœuds de S6"
	controle_dtb_dvfs "$D/s6.dtb" 1 1 && controle_dtb_dvfs "$D/s5.dtb" 0 1 && controle_dtb_dvfs "$D/s0.dtb" 0 1 && controle_dtb_dvfs "$D/s0.dtb" 1 0 &&
		ok "controle_dtb_dvfs : arbres avec et sans S6 acceptés" || ko "controle_dtb_dvfs refuse un arbre juste"
	! controle_dtb_dvfs "$D/s6.dtb" 0 1 2>/dev/null && ! controle_dtb_dvfs "$D/s6.dtb" 1 0 2>/dev/null && ! controle_dtb_dvfs "$D/s5.dtb" 1 1 2>/dev/null &&
		ok "controle_dtb_dvfs : S6 sans SOCLE=1 ou sans TMU=1 refusé, et l'inverse" || ko "controle_dtb_dvfs accepte un arbre faux"
	controle_dtb_socle "$D/s6.dtb" 1 && ! controle_dtb_socle "$D/s6.dtb" 0 2>/dev/null && ok "controle_dtb_socle : l'arbre de S6 passe avec SO=1, refusé avec SO=0" || ko "controle_dtb_socle et S6"
	# le même arbre, vu par le contrôle du TMU d'aujourd'hui : ce qu'il faut assouplir
	[ "$(fdtget -l "$D/s6.dtb" /thermal-zones/big-thermal | sort | tr '\n' ' ')" = "cooling-maps trips " ] &&
		[ "$(fdtget -l "$D/s6.dtb" /thermal-zones/little-thermal | tr '\n' ' ')" = "trips " ] &&
		ok "zones : cooling-maps dans big et mid seulement (controle_dtb_tmu à assouplir, fragment point 9c)" || ko "zones thermiques"
	# seuils inchangés par S6 : mêmes points qu'avec le TMU seul
	a=$("$DTC" -q -I dtb -O dts "$D/s5.dtb" | sed -n '/thermal-zones {/,/^\t};/p' | grep -E 'temperature|hysteresis|type' | tr -d '\t ')
	b=$("$DTC" -q -I dtb -O dts "$D/s6.dtb" | sed -n '/thermal-zones {/,/^\t};/p' | grep -E 'temperature|hysteresis|type' | tr -d '\t ')
	[ -n "$a" ] && [ "$a" = "$b" ] && ok "points des zones thermiques : inchangés par S6 ($(grep -c temperature <<<"$a") températures)" || ko "S6 change un point thermique"
	faute() {	# faute NOM NŒUD PROPRIÉTÉ TYPE VALEUR…
		local n=$1 nd=$2 pr=$3 ty=$4; shift 4
		cp "$D/s6.dtb" "$D/f.dtb"
		fdtput -t "$ty" "$D/f.dtb" "$nd" "$pr" "$@" || { ko "faute $n : fdtput"; return; }
		controle_dtb_dvfs "$D/f.dtb" 1 1 2>/dev/null && ko "faute « $n » acceptée" || ok "faute « $n » refusée"
	}
	d=/firmware/power-management/dvfs
	faute "maximum de big à 2 600 MHz" $d/big ztos,max-khz u 2600000
	faute "plancher de little à 130 MHz" $d/little ztos,floor-khz u 130000
	faute "plafond de mid au maximum" $d/mid ztos,ceiling-khz u 2210000
	faute "domaine de big = 10 (g3d)" $d/big ztos,domain u 10
	faute "canal 2 (PMIC)" $d ztos,acpm-channel u 2
	faute "fvmap ailleurs" $d ztos,fvmap x 0x28000
	faute "PLL de mid = celui de big" $d/mid ztos,pll x 0x1d120120
	faute "cpu4 sans refroidisseur" /cpus/cpu@4 '#cooling-cells' u 3
	faute "assigned-clock-rates" $d assigned-clock-rates u 1053000000
	faute "table d'OPP" /cpus/cpu@0 operating-points-v2 x 1
	faute "cooling-map de big sur les petits cœurs" /thermal-zones/big-thermal/cooling-maps/map0 cooling-device x \
		"$(fdtget -t x "$D/s6.dtb" /cpus/cpu@0 phandle)" 0xffffffff 0xffffffff "$(fdtget -t x "$D/s6.dtb" /cpus/cpu@1 phandle)" 0xffffffff 0xffffffff
else
	ko "arbre matériel : $(head -n 5 "$T"/d-s6 "$T"/d-s5 "$T"/d-s0 2>/dev/null)"
fi
# la configuration
base='CONFIG_ZTOS_EXYNOS9820_CLK=y\nCONFIG_EXYNOS_MBOX=m\nCONFIG_EXYNOS_ACPM_PROTOCOL=m\nCONFIG_MFD_SEC_ACPM=m\n'
s6='CONFIG_CPU_FREQ=y\nCONFIG_CPU_FREQ_GOV_SCHEDUTIL=y\nCONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y\nCONFIG_CPU_THERMAL=y\nCONFIG_CPU_FREQ_THERMAL=y\nCONFIG_RTC_DRV_S5M=y\nCONFIG_RTC_SYSTOHC=y\n'
printf "$base$s6" > "$T/c1"; printf "$base" > "$T/c2"; printf "$base$s6"'CONFIG_CPUFREQ_DT=y\n' > "$T/c3"
printf '# CONFIG_CPU_FREQ is not set\n' > "$T/c0"; printf 'CONFIG_CPU_FREQ=y\n' > "$T/c4"
controle_config_socle "$T/c1" 1 && controle_config_socle "$T/c0" 0 && ! controle_config_socle "$T/c2" 1 2>/dev/null &&
	! controle_config_socle "$T/c3" 1 2>/dev/null && ! controle_config_socle "$T/c4" 0 2>/dev/null &&
	ok "controle_config_socle : cpufreq avec SOCLE=1 seulement, aucun pilote cpufreq du noyau" || ko "controle_config_socle"

# 5. zsocle-b1lte et la liste noire
Z=$R/devices/samsung-beyond1lte/overlay
grep -q '^	dvfs) echo "zt_cpufreq_exynos9820 zt_g3d_exynos9820" ;;' "$Z/usr/local/sbin/zsocle-b1lte" && grep -qx 'blacklist zt_cpufreq_exynos9820' "$Z/etc/modprobe.d/zsocle-b1lte.conf" &&
	grep -qx 'blacklist zt_g3d_exynos9820' "$Z/etc/modprobe.d/zsocle-b1lte.conf" &&
	ok "zsocle-b1lte : pièce dvfs = zt_cpufreq_exynos9820 puis zt_g3d_exynos9820, tous deux sur liste noire" || ko "zsocle-b1lte : pièce dvfs"
[ "$(modules_socle | sort | tr '\n' ' ')" = "$(sed -n 's/^blacklist //p' "$Z/etc/modprobe.d/zsocle-b1lte.conf" | sort | tr '\n' ' ')" ] &&
	ok "modules_socle du fragment = la liste noire" || ko "modules_socle et la liste noire diffèrent"
grep -q 'MODULE_DEVICE_TABLE(of, zt_of_match)' "$PIL" && grep -q '"ztos,exynos9820-cpufreq"' "$PIL" && grep -q '\.name = "zt-cpufreq-exynos9820"' "$PIL" &&
	ok "pilote : alias of:ztos,exynos9820-cpufreq (d'où la liste noire), nom zt-cpufreq-exynos9820 (lu par zsocle-b1lte)" || ko "pilote : alias ou nom"

# zgov-b1lte cède la place quand le noyau tient l'ACPM (un seul propriétaire)
U=$Z/etc/systemd/system
grep -qx 'ConditionPathExists=!/run/zsocle-b1lte/acpm' "$U/zgov-b1lte.service" && grep -q '^After=.* zsocle-b1lte.service$' "$U/zgov-b1lte.service" &&
	grep -q '^Before=.* zgov-b1lte.service' "$U/zsocle-b1lte.service" && grep -q ': > "$RUN/acpm"' "$Z/usr/local/sbin/zsocle-b1lte" &&
	ok "zgov-b1lte : ne démarre pas quand zsocle-b1lte a posé sa marque (après lui dans l'ordre)" || ko "zgov-b1lte et la marque du socle"

echo "test-socle-s6 : $OK OK, $KO KO"
[ "$KO" = 0 ]
