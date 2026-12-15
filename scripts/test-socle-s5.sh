#!/bin/bash
# test-socle-s5.sh : essai à vide de la marche S5 du socle, la RTC du S2MPS19
# par le noyau (rtc-s5m), décisions D1 et D2 (docs/versions/06-socle.md,
# section 20). Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-14. Dans WSL.
#
#   bash scripts/test-socle-s5.sh [--no-build]
#
# Sur des COPIES de Linux 7.3.7 (~/src/linux-7.3.7, jamais modifié), contre
# l'arbre construit ~/src/b1-build/linux-7.3.7/out-b1 (lu seulement).
#   1. le correctif : refusé sans S3, posé après, idempotent, seulement des
#      ajouts dans rtc-s5m.c et sec-common.c ;
#   2. compilation W=1 de sec-acpm, sec-common, sec-irq et rtc-s5m avec nos
#      en-têtes (sauf --no-build) ;
#   3. le texte : tables du regmap « rtc », sonde sans écriture, attente 1 ms,
#      chemin I2C intact ;
#   4. zsocle-b1lte (pièce rtc), zrtc-b1lte qui cède la place, configuration.
# La simulation des commandes : scripts/sim-socle-w7.sh.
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
[ -f "$K/drivers/rtc/rtc-s5m.c" ] && [ -d "$O/scripts" ] || { echo "sources ($K) ou arbre construit ($O) absents"; exit 2; }
P=$R/scripts/patch-rtc-s5m-s2mps19.py

# 1. correctif
C=$T/k
mkdir -p "$C/drivers/mfd" "$C/drivers/regulator" "$C/drivers/rtc" "$C/include/linux/mfd/samsung"
cp "$K"/drivers/mfd/sec-{acpm,common,irq}.c "$K/drivers/mfd/sec-core.h" "$C/drivers/mfd/"
cp "$K/drivers/regulator/Makefile" "$C/drivers/regulator/"
cp "$K/drivers/rtc/rtc-s5m.c" "$C/drivers/rtc/"
cp "$K/include/linux/mfd/samsung/"*.h "$C/include/linux/mfd/samsung/"
python3 -I "$P" "$C" 2>/dev/null; rc=$?
[ $rc != 0 ] && cmp -s "$K/drivers/rtc/rtc-s5m.c" "$C/drivers/rtc/rtc-s5m.c" && ok "sans patch-sec-s2mps19 : refusé, rien changé" || ko "sans S3 : code $rc"
python3 -I "$R/scripts/patch-sec-s2mps19.py" "$C" "$R" && python3 -I "$P" "$C" &&
	( cd "$C" && sha256sum drivers/rtc/rtc-s5m.c drivers/mfd/sec-acpm.c drivers/mfd/sec-common.c > "$T/s1" ) &&
	python3 -I "$P" "$C" && ( cd "$C" && sha256sum -c --quiet "$T/s1" ) && ok "posé après S3, idempotent" || ko "pose"
n=0; for f in drivers/rtc/rtc-s5m.c drivers/mfd/sec-acpm.c drivers/mfd/sec-common.c; do grep -q 'ztos beyond1lte: S2MPS19 RTC' "$C/$f" && n=$((n + 1)); done
[ $n = 3 ] && ok "marque « S2MPS19 RTC » dans rtc-s5m.c, sec-acpm.c, sec-common.c" || ko "marque : $n fichier(s)"
[ "$(diff "$K/drivers/rtc/rtc-s5m.c" "$C/drivers/rtc/rtc-s5m.c" | grep -c '^<')" = 0 ] &&
	[ "$(diff "$K/drivers/mfd/sec-common.c" "$C/drivers/mfd/sec-common.c" | grep -c '^<')" = 0 ] &&
	ok "rtc-s5m.c (+$(diff "$K/drivers/rtc/rtc-s5m.c" "$C/drivers/rtc/rtc-s5m.c" | grep -c '^>')) et sec-common.c : seulement des ajouts" || ko "lignes retirées"
V=$T/vide; mkdir -p "$V/drivers/mfd" "$V/drivers/rtc"; cp -r "$C/drivers/mfd" "$V/drivers/"; echo rien > "$V/drivers/rtc/rtc-s5m.c"
cp "$K/drivers/mfd/sec-acpm.c" "$V/drivers/mfd/sec-acpm.c"; sed -i '1i /* ztos beyond1lte: S2MPS19 (essai) */' "$V/drivers/mfd/sec-acpm.c"
python3 -I "$P" "$V" 2>/dev/null && ko "rtc-s5m.c étranger : accepté" ||
	{ cmp -s "$K/drivers/mfd/sec-acpm.c" <(sed 1d "$V/drivers/mfd/sec-acpm.c") && ok "rtc-s5m.c étranger : refusé" || ko "refus partiel : sec-acpm.c changé"; }

# 2. compilation W=1
if [ "$BUILD" = 1 ]; then
	LI="-I$K/arch/arm64/include -I$O/arch/arm64/include/generated -I$C/include -I$K/include -I$O/include"
	LI="$LI -I$K/arch/arm64/include/uapi -I$O/arch/arm64/include/generated/uapi -I$K/include/uapi -I$O/include/generated/uapi"
	LI="$LI -include $K/include/linux/compiler-version.h -include $K/include/linux/kconfig.h"
	M=$T/m; mkdir -p "$M"; cp "$C"/drivers/mfd/sec-*.[ch] "$C/drivers/rtc/rtc-s5m.c" "$M/"
	printf 'obj-m += sec-acpm.o rtc-s5m.o\n' > "$M/Kbuild"
	{ make -s -C "$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- W=1 KBUILD_MODPOST_WARN=1 LINUXINCLUDE="$LI" M="$M" -j"$(nproc)" modules &&
	  make -s -C "$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- W=1 LINUXINCLUDE="$LI" M="$M" sec-common.o sec-irq.o; } > "$T/build.log" 2>&1
	n=$(ls "$M"/sec-acpm.ko "$M"/rtc-s5m.ko "$M"/sec-common.o "$M"/sec-irq.o 2>/dev/null | wc -l)
	if grep -v modpost "$T/build.log" | grep -q 'warning:'; then ko "avertissements"; grep -m 10 'warning:' "$T/build.log"; elif [ "$n" = 4 ]; then
		ok "sec-acpm, sec-common, sec-irq, rtc-s5m compilés, W=1, sans avertissement"
	else ko "compilation"; head -n 30 "$T/build.log"; fi
	modinfo "$M/rtc-s5m.ko" 2>/dev/null | grep -q 'platform:s2mps19-rtc' && ok "rtc-s5m : alias platform:s2mps19-rtc" || ko "alias de rtc-s5m"
fi

# 3. le texte
A=$C/drivers/mfd/sec-acpm.c
rd=$(sed -n '/^static const struct regmap_range s2mps19_rtc_rd\[\]/,/^};/p' "$A" | grep -o 'regmap_reg_range([^)]*)' | tr '\n' ' ')
wr=$(sed -n '/^static const struct regmap_range s2mps19_rtc_wr\[\]/,/^};/p' "$A" | grep -o 'regmap_reg_range([^)]*)' | tr '\n' ' ')
[ "$rd" = "regmap_reg_range(S2MPS19_RTC_CTRL, S2MPS19_RTC_A0YEAR) " ] &&
	[ "$wr" = "regmap_reg_range(S2MPS19_RTC_UPDATE, S2MPS19_RTC_UPDATE) regmap_reg_range(S2MPS19_RTC_SEC, S2MPS19_RTC_A0YEAR) " ] &&
	ok "regmap rtc : lecture 0x00-0x12 ; écriture UPDATE et 0x05-0x12 seulement (liste blanche de zrtc-b1lte)" || ko "tables : rd=$rd wr=$wr"
H=$R/kernel/beyond1lte/pmic/s2mps19.h
v() { sed -n "s/^#define $1[[:space:]]*\(0x[0-9a-f]*\).*/\1/p" "$H"; }
[ "$(v S2MPS19_RTC_CTRL) $(v S2MPS19_RTC_UPDATE) $(v S2MPS19_RTC_CAP_SEL) $(v S2MPS19_RTC_SEC) $(v S2MPS19_RTC_A0SEC) $(v S2MPS19_RTC_A0YEAR) $(v S2MPS19_PMIC_STATUS2)" = "0x00 0x02 0x03 0x05 0x0c 0x12 0x0f" ] &&
	ok "en-tête : CTRL 0x00, UPDATE 0x02, CAP_SEL 0x03, SEC 0x05, A0SEC 0x0c, A0YEAR 0x12, STATUS2 0x0f (Samsung, zrtc-b1lte)" || ko "en-tête"
cfg=$(sed -n '/^static const struct regmap_config s2mps19_regmap_config_rtc/,/^};/p' "$A")
grep -q 'REGCACHE_NONE' <<<"$cfg" && ! grep -q 'num_reg_defaults_raw' <<<"$cfg" && grep -q '\.regmap_cfg_rtc = &s2mps19_regmap_config_rtc' "$A" &&
	ok "regmap rtc : sans cache, sans lecture initiale, dans s2mps19_data" || ko "regmap rtc : cache"
grep -q 'MFD_CELL_RES("s2mps19-rtc", s2mps19_rtc_resources)' "$C/drivers/mfd/sec-common.c" && grep -q 'DEFINE_RES_IRQ_NAMED(S2MPS19_IRQ_RTCA0, "alarm")' "$C/drivers/mfd/sec-common.c" &&
	ok "cellule s2mps19-rtc, interruption « alarm » = RTCA0" || ko "cellule"
S=$C/drivers/rtc/rtc-s5m.c
ini=$(awk '/^static int s5m8767_rtc_init_reg/,/^}/' "$S" | awk '/case S2MPS19:/,/break;/')
grep -q 'regmap_read(info->regmap, S2MPS19_RTC_CTRL' <<<"$ini" && grep -q 'regmap_read(info->regmap, S2MPS19_RTC_CAP_SEL' <<<"$ini" &&
	! grep -qE 'regmap_(write|update_bits|set_bits|raw_write)|set_alarm_reg' <<<"$ini" &&
	ok "sonde du S2MPS19 : CTRL et CAP_SEL lus, rien écrit" || ko "sonde : $ini"
[ "$(grep -c 'fsleep(info->regs->udr_wait_us)' "$S")" = 2 ] && grep -q '\.udr_wait_us		= 1000,' "$S" &&
	ok "1 ms après chaque bit UDR (RUDR avant lecture, WUDR et AUDR avant le contrôle), comme Samsung" || ko "attente UDR"
[ "$(awk '/^static int s5m_rtc_probe/,/^}/' "$S" | grep -c 'case S2MPS19')" = 0 ] &&
	ok "chemin I2C de la sonde inchangé (pas de S2MPS19)" || ko "chemin I2C touché"
[ "$(grep -c 'case S2MPS19:' "$S")" = 9 ] && ok "S2MPS19 dans les neuf aiguillages sur le type (dont l'alarme en attente et l'initialisation)" || ko "aiguillages : $(grep -c 'case S2MPS19:' "$S")"

# 4. zsocle-b1lte, zrtc-b1lte, configuration
Z=$R/devices/samsung-beyond1lte/overlay
grep -q '^	rtc) echo rtc_s5m ;;' "$Z/usr/local/sbin/zsocle-b1lte" && grep -q '^	rtc) lie s5m-rtc ;;' "$Z/usr/local/sbin/zsocle-b1lte" &&
	ok "zsocle-b1lte : pièce rtc écrite (rtc_s5m, liaison de s5m-rtc)" || ko "zsocle-b1lte : pièce rtc"
U=$Z/etc/systemd/system
grep -qx 'ConditionPathExists=!/run/zsocle-b1lte/acpm' "$U/zrtc-b1lte.service" && grep -q '^After=.* zsocle-b1lte.service$' "$U/zrtc-b1lte.service" &&
	grep -q '^Before=.* zrtc-b1lte.service' "$U/zsocle-b1lte.service" &&
	ok "zrtc-b1lte : ne démarre pas quand le noyau tient l'ACPM (décision D1)" || ko "zrtc-b1lte et la marque du socle"
. "$R/scripts/fragment-socle-build-boot.sh"
base='CONFIG_ZTOS_EXYNOS9820_CLK=y\nCONFIG_EXYNOS_MBOX=m\nCONFIG_EXYNOS_ACPM_PROTOCOL=m\nCONFIG_MFD_SEC_ACPM=m\nCONFIG_CPU_FREQ=y\nCONFIG_CPU_FREQ_GOV_SCHEDUTIL=y\nCONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y\nCONFIG_CPU_THERMAL=y\nCONFIG_CPU_FREQ_THERMAL=y\n'
printf "${base}CONFIG_RTC_DRV_S5M=y\nCONFIG_RTC_SYSTOHC=y\n" > "$T/c1"; printf "${base}CONFIG_RTC_SYSTOHC=y\n" > "$T/c2"; printf "${base}CONFIG_RTC_DRV_S5M=y\n" > "$T/c3"
controle_config_socle "$T/c1" 1 && ! controle_config_socle "$T/c2" 1 2>/dev/null && ! controle_config_socle "$T/c3" 1 2>/dev/null &&
	ok "controle_config_socle : RTC_DRV_S5M=y et RTC_SYSTOHC=y exigés avec SOCLE=1" || ko "controle_config_socle et la RTC"
grep -q 'patch-rtc-s5m-s2mps19.py' "$R/scripts/fragment-socle-build-boot.sh" && ok "fragment : point 10 (correctif RTC après S3)" || ko "fragment : point 10"

echo "test-socle-s5 : $OK OK, $KO KO"
[ "$KO" = 0 ]
