#!/bin/bash
# test-socle-s3.sh : essai à vide de la marche S3 du socle (PMIC S2MPS19 par
# l'ACPM, docs/versions/06-socle.md section 15). Écrit pour ztOS beyond1lte
# par x13alx, avec Claude (Anthropic), 2026-12-12. Dans WSL.
#
#   bash scripts/test-socle-s3.sh [--no-build]
#
# Sur des COPIES (dossier temporaire) des fichiers touchés de Linux 7.3.7
# (~/src/linux-7.3.7, jamais modifié), compilés contre l'arbre construit
# ~/src/b1-build/linux-7.3.7/out-b1 (lu seulement), nos en-têtes placés avant
# ceux des sources (LINUXINCLUDE). Variables : ZT_K, ZT_O.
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
[ -f "$K/drivers/mfd/sec-acpm.c" ] && [ -f "$O/.config" ] || { echo "sources ($K) ou arbre construit ($O) absents"; exit 2; }

C=$T/k
mkdir -p "$C/drivers/mfd" "$C/drivers/regulator" "$C/include/linux/mfd/samsung"
cp "$K"/drivers/mfd/sec-{acpm,common,irq}.c "$K/drivers/mfd/sec-core.h" "$C/drivers/mfd/"
cp "$K/drivers/regulator/Makefile" "$C/drivers/regulator/"
cp "$K/include/linux/mfd/samsung/core.h" "$C/include/linux/mfd/samsung/"
P="python3 -I $R/scripts/patch-sec-s2mps19.py"

# 1. correctif : appliqué, idempotent, refus sur un fichier étranger
$P "$C" "$R" && (cd "$C" && find . -type f | sort | xargs md5sum) > "$T/s1" &&
	$P "$C" "$R" && (cd "$C" && find . -type f | sort | xargs md5sum) > "$T/s2" && cmp -s "$T/s1" "$T/s2" &&
	ok "patch-sec-s2mps19 : appliqué, idempotent" || ko "patch-sec-s2mps19"
B=$T/b; cp -r "$C" "$B"; rm -f "$B/drivers/mfd/sec-irq.c"
cp "$K/drivers/mfd/sec-irq.c" "$B/drivers/mfd/"; sed -i 's/s2mpg1x_add_chained_pmic(/autre_nom(/' "$B/drivers/mfd/sec-irq.c"
cp "$K/drivers/mfd/sec-acpm.c" "$K/drivers/mfd/sec-common.c" "$B/drivers/mfd/"; cp "$K/include/linux/mfd/samsung/core.h" "$B/include/linux/mfd/samsung/"
$P "$B" "$R" 2>/dev/null && ko "texte inattendu : accepté" || ok "texte inattendu (sec-irq.c changé) : refusé"
r=""
for f in drivers/mfd/sec-irq.c drivers/mfd/sec-common.c include/linux/mfd/samsung/core.h; do
	d=$(diff "$K/$f" "$C/$f" | grep -c '^<')
	[ "$d" = 0 ] || r="$r $f:-$d"
done
d=$(diff "$K/drivers/mfd/sec-acpm.c" "$C/drivers/mfd/sec-acpm.c" | grep '^<' | tr -d '	 ' | tr '
' ' ')
[ "$d" = "<regmap=sec_pmic_acpm_regmap_init(dev,shared_ctx,SEC_PMIC_ACPM_ACCESSTYPE_METER, <pdata->regmap_cfg_meter,true); <if(IS_ERR(regmap)) <returnPTR_ERR(regmap); " ] || r="$r sec-acpm.c:$d"
[ -z "$r" ] && ok "seulement des ajouts dans 7.3.7, sauf le bloc « meter » de sec-acpm.c rendu facultatif (4 lignes)" || ko "lignes retirées :$r"

# 2. compilation W=1
if [ "$BUILD" = 1 ]; then
	LI="-I$K/arch/arm64/include -I$O/arch/arm64/include/generated -I$C/include -I$K/include -I$O/include"
	LI="$LI -I$K/arch/arm64/include/uapi -I$O/arch/arm64/include/generated/uapi -I$K/include/uapi -I$O/include/generated/uapi"
	LI="$LI -include $K/include/linux/compiler-version.h -include $K/include/linux/kconfig.h"
	M=$T/m; mkdir -p "$M"
	cp "$C"/drivers/mfd/sec-*.[ch] "$C/drivers/regulator/s2mps19-ztos-regulator.c" "$M/"
	# sec-common et sec-irq sont intégrés (MFD_SEC_CORE=y) : compilés en
	# objets seulement ; modpost en avertissement (symboles de l'ACPM, module
	# pas construit dans out-b1), seuls les avertissements du compilateur comptent
	printf 'obj-m += sec-acpm.o s2mps19-ztos-regulator.o\n' > "$M/Kbuild"
	{ make -s -C "$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- W=1 KBUILD_MODPOST_WARN=1 LINUXINCLUDE="$LI" M="$M" -j"$(nproc)" modules &&
	  make -s -C "$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- W=1 LINUXINCLUDE="$LI" M="$M" sec-common.o sec-irq.o; } > "$T/build.log" 2>&1
	n=$(ls "$M"/sec-acpm.ko "$M"/s2mps19-ztos-regulator.ko "$M"/sec-common.o "$M"/sec-irq.o 2>/dev/null | wc -l)
	if grep -v modpost "$T/build.log" | grep -q 'warning:'; then ko "avertissements"; grep -m 10 'warning:' "$T/build.log"; elif [ "$n" = 4 ]; then
		ok "sec-acpm, sec-common + sec-irq, s2mps19-ztos-regulator compilés, W=1, sans avertissement"
	else ko "compilation"; head -n 30 "$T/build.log"; fi
	modinfo "$M/sec-acpm.ko" 2>/dev/null | grep -q 'samsung,s2mps19-pmic' && ok "sec-acpm : alias samsung,s2mps19-pmic" || ko "alias de sec-acpm"
	modinfo "$M/s2mps19-ztos-regulator.ko" 2>/dev/null | grep -q 'platform:s2mps19-regulator' && ok "sorties : alias platform:s2mps19-regulator" || ko "alias des sorties"
fi

# 3. contrôles du texte
A=$C/drivers/mfd/sec-acpm.c
cfg=$(sed -n '/^static const struct regmap_config s2mps19_regmap_config_/,/^};/p' "$A")
[ "$(grep -c 'REGCACHE_NONE' <<<"$cfg")" = 2 ] && ! grep -q 'num_reg_defaults_raw\|volatile_table' <<<"$cfg" &&
	ok "deux regmaps sans cache, sans lecture initiale, sans table volatile (update = une commande UPDATE)" || ko "regmaps : cache"
w=$(sed -n '/^static const struct regmap_range s2mps19_pmic_wr\[\]/,/^};/p' "$A" | grep -o 'regmap_reg_range(0x[0-9a-f]*, 0x[0-9a-f]*)' | tr '\n' ' ')
[ "$w" = "regmap_reg_range(0x07, 0x0d) regmap_reg_range(0x57, 0x58) regmap_reg_range(0x60, 0x60) " ] &&
	ok "écriture permise : INT1M-INT7M, L18CTRL, L19CTRL, L27CTRL, rien d'autre" || ko "table d'écriture pmic : $w"
w=$(sed -n '/^static const struct regmap_range s2mps19_common_wr\[\]/,/^};/p' "$A" | grep -o 'regmap_reg_range(0x[0-9a-f]*, 0x[0-9a-f]*)' | tr '\n' ' ')
[ "$w" = "regmap_reg_range(0x02, 0x02) " ] && ok "common : seul INT_MASK s'écrit" || ko "table d'écriture common : $w"
grep -q 'case S2MPS19:	/\* register 0 of the pmic block is INT1' "$C/drivers/mfd/sec-common.c" &&
	ok "sec_pmic_dump_rev : pas de lecture d'INT1 (précieux) pour le S2MPS19" || ko "dump_rev"
grep -q '\.acpm_chan_id = 2,' <<<"$(sed -n '/^static const struct sec_pmic_acpm_platform_data s2mps19_data/,/^};/p' "$A")" &&
	grep -q '\.speedy_channel = 0,' <<<"$(sed -n '/^static const struct sec_pmic_acpm_platform_data s2mps19_data/,/^};/p' "$A")" &&
	ok "canal ACPM 2, SPEEDY 0 (relevé, zacpm-b1lte)" || ko "canaux"
G=$R/kernel/beyond1lte/pmic/s2mps19-ztos-regulator.c
grep -q 'valid_ops_mask &= ~REGULATOR_CHANGE_VOLTAGE' "$G" && grep -q 'valid_ops_mask &= ~REGULATOR_CHANGE_STATUS' "$G" &&
	ok "sorties : droit de tension retiré à toutes, droit d'état aux non commutables" || ko "droits"
sw=$(grep -o '{ "ldo[0-9]*m", true' "$G" | grep -o 'ldo[0-9]*m' | tr '\n' ' ')
[ "$sw" = "ldo18m ldo19m ldo27m " ] && ok "commutables : ldo18m ldo19m ldo27m seulement" || ko "commutables : $sw"
[ "$(grep -c 'false, S2MPS19_LDO(.*s2mps19_ldo_ro_ops)' "$G")" = 2 ] && ! sed -n '/s2mps19_ldo_ro_ops = {/,/^};/p' "$G" | grep -q 'enable\b\|disable' &&
	ok "non commutables : opérations en lecture seule (ni enable ni disable)" || ko "opérations des non commutables"
for v in "L19CTRL, 700000, 25000, 0x80" "L27CTRL, 1800000, 25000, 0xc0" "L18CTRL, 700000, 12500, 0xc0"; do
	grep -q "$v" "$G" || ko "valeur d'allumage : $v"
done
ok "valeurs d'allumage de zacpm-b1lte (0x58 : 0x80, 0x60 : 0xc0, 0x57 : 0xc0), groupes de Samsung"


# 4. arbre matériel : nœud PMIC (règles de 15.3 : aucune écriture à l'enregistrement)
if [ -x "$O/scripts/dtc/dtc" ]; then
	D=$T/dt; mkdir -p "$D/inc/dt-bindings/clock"
	cp "$R"/kernel/beyond1lte/*.dts "$R"/kernel/beyond1lte/*.dtsi "$D/"
	cp "$R/kernel/beyond1lte/clk/samsung,exynos9820-ztos.h" "$D/inc/dt-bindings/clock/"
	printf '#include "exynos9820-beyond1lte-socle.dtsi"\n' >> "$D/exynos9820-beyond1lte.dts"
	( cd "$D" && cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I inc -I "$K/include" -I "$K/scripts/dtc/include-prefixes" \
		exynos9820-beyond1lte.dts > b.pre.dts && "$O/scripts/dtc/dtc" -I dts -O dtb -o b.dtb b.pre.dts ) > "$T/d" 2>&1
	P=/firmware/power-management/pmic
	if [ -f "$D/b.dtb" ]; then
		grep -iE 'pmic|regulator|ldo' "$T/d" && ko "dtc : avertissement sur le nœud PMIC" || ok "arbre compilé avec le nœud PMIC, sans avertissement dessus"
		[ "$(fdtget -t s "$D/b.dtb" $P compatible)" = samsung,s2mps19-pmic ] && ok "PMIC sous l'ACPM, samsung,s2mps19-pmic" || ko "PMIC : compatible"
		g=$(fdtget -t x "$D/b.dtb" /soc@0/pinctrl@15850000/gpa0-gpio-bank phandle 2>/dev/null)
		ie=$(fdtget -t x "$D/b.dtb" $P interrupts-extended)
		[ -n "$g" ] && [ "$ie" = "$g 1 8" ] && ok "interruption : gpa0-1, niveau bas (comme Samsung et B0)" || ko "interruption : $ie (gpa0 = ${g:-?})"
		[ "$(fdtget -l "$D/b.dtb" $P/regulators | tr '\n' ' ')" = "ldo18m ldo19m ldo27m " ] && ok "sorties décrites : ldo18m ldo19m ldo27m seulement" || ko "sorties : $(fdtget -l "$D/b.dtb" $P/regulators | tr '\n' ' ')"
		bad=""
		for n in ldo18m ldo19m ldo27m; do
			for p in $(fdtget -p "$D/b.dtb" $P/regulators/$n); do
				[ "$p" = regulator-name ] || bad="$bad $n:$p"
			done
		done
		[ -z "$bad" ] && ok "sorties : seulement regulator-name (ni tension, ni rampe, ni mode, ni always-on, ni boot-on)" || ko "propriétés interdites :$bad"
		fdtget "$D/b.dtb" $P wakeup-source > /dev/null 2>&1 && ko "wakeup-source présent" || ok "pas de wakeup-source (laissé à la ligne veille)"
	else
		ko "arbre matériel : $(head -n 5 "$T/d")"
	fi
fi

echo "test-socle-s3 : $OK OK, $KO KO"
[ "$KO" = 0 ]
