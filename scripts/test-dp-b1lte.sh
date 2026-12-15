#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6
#
# test-dp-b1lte : la sortie vidéo par USB-C de la 0.6, ligne 13 : notre
# pilote DP (kernel/beyond1lte/dp/zdp-b1lte.c), la partie DECON2 de
# bx-decon, le nœud DT. À vide : rien sur le téléphone. Contrôles du texte
# (aucun accès au chargement, tout accès derrière dry), dtc sur un arbre
# réduit ; avec --compiler, les deux modules seuls contre l'arbre déjà
# configuré (WORK/linux-7.3.7/out-b1, quelques secondes), sans reconstruire
# le noyau.
#
# Usage : bash scripts/test-dp-b1lte.sh [--compiler]
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
KB=$ROOT/kernel/beyond1lte
ZDP=$KB/dp/zdp-b1lte.c
BX=$KB/decon/bx-decon.c
DTSI=$KB/exynos9820-beyond1lte-dp.dtsi
WORK=${WORK:-$HOME/src/b1-build}
COMPILER=0; [ "${1:-}" = --compiler ] && COMPILER=1
ok=0 ko=0
vrai() { local nom=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok+1)); echo "OK  $nom"; else ko=$((ko+1)); echo "KO  $nom"; fi; }
# corps d'une fonction C : corps FICHIER NOM
corps() { awk -v n="$2" '$0 ~ "^[a-z].*[ *]" n "\\(" {p=1} p {print} p && /^}/ {exit}' "$1"; }
export -f corps
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

# --- zdp-b1lte
vrai "zdp : en-tête, licence, modèle cité, code ztOS" bash -c 'grep -q "SPDX-License-Identifier: GPL-2.0-only" "$1" && grep -q "linux-beyond0lte e4852ec" "$1" && grep -q "Written for ztOS" "$1" && grep -q "releves/06-live.dts" "$1"' _ "$ZDP"
vrai "zdp : dry=1 par défaut, 0444" bash -c 'grep -q "static int zdp_dry = ZDP_DRY_NO_ACCESS;" "$1" && grep -q "module_param_named(dry, zdp_dry, int, 0444);" "$1" && grep -q "define ZDP_DRY_NO_ACCESS\s*1" "$1"' _ "$ZDP"
vrai "zdp : sondage sans registre, GPIO posé, pinctrl, horloge ni PHY" bash -c 'b=$(corps "$1" zdp_probe); [ -n "$b" ] && ! grep -qE "zdp_rd|zdp_wr|zdp_rmw|readl|writel|gpiod_set|gpiod_direction|gpiod_get_value|pinctrl_select|clk_prepare|clk_enable|phy_init|phy_power|phy_configure" <<<"$b"' _ "$ZDP"
vrai "zdp : GPIO pris tels quels (GPIOD_ASIS), aucun GPIOD_OUT ni GPIOD_IN" bash -c '[ "$(grep -c "GPIOD_ASIS" "$1")" = 3 ] && ! grep -qE "GPIOD_OUT_|GPIOD_IN\b" "$1"' _ "$ZDP"
vrai "zdp : allumage refusé hors dry=0, avant tout accès" bash -c 'b=$(corps "$1" zdp_power_on); a=$(grep -n "zdp_allowed(dp)" <<<"$b" | head -1 | cut -d: -f1); c=$(grep -nE "clk_prepare_enable|zdp_wr|gpiod_|pinctrl_select|phy_init" <<<"$b" | head -1 | cut -d: -f1); [ -n "$a" ] && [ -n "$c" ] && [ "$a" -lt "$c" ] && corps "$1" zdp_allowed | grep -q "zdp_dry) == ZDP_DRY_NONE"' _ "$ZDP"
vrai "zdp : lecture (dry=2) : trois lectures, aucune écriture, ni GPIO ni PHY" bash -c 'b=$(corps "$1" zdp_read_only); grep -q "!= ZDP_DRY_READ" <<<"$b" && [ "$(grep -c "zdp_rd(" <<<"$b")" = 3 ] && ! grep -qE "zdp_wr|zdp_rmw|writel|gpiod_|phy_" <<<"$b"' _ "$ZDP"
vrai "zdp : AUX seulement allumé (donc dry=0)" bash -c 'corps "$1" zdp_aux_transfer | grep -q "if (!READ_ONCE(dp->powered))" && corps "$1" zdp_power_on | grep -q "WRITE_ONCE(dp->powered, true)"' _ "$ZDP"
vrai "zdp : debugfs sans écriture DPCD" bash -c '! grep -q "drm_dp_dpcd_write(" "$1" && ! grep -q "\"dpcd\"" "$1"' _ "$ZDP"
vrai "zdp : jamais connecté sous dry ; HPD et relance du lien seulement en dry=0" bash -c 'corps "$1" zdp_detect | grep -q "!= ZDP_DRY_NONE" && corps "$1" zdp_hpd_work | grep -q "== ZDP_DRY_NONE" && corps "$1" zdp_port_event | grep -q "== ZDP_DRY_NONE"' _ "$ZDP"
vrai "zdp : prise (ligne 3) par symbol_get, sans dépendance au chargement" bash -c 'grep -q "symbol_get(zb1lte_dp_port_register_notifier)" "$1" && grep -q "int zb1lte_dp_port_register_notifier" "$2"' _ "$ZDP" "$KB/dp/zdp-port-b1lte.h"
vrai "zdp : modes plafonnés à 1920x1080 en première passe" bash -c 'grep -q "define ZDP_MAX_W\s*1920" "$1" && grep -q "define ZDP_MAX_H\s*1080" "$1" && corps "$1" zdp_mode_valid | grep -q "ZDP_MAX_W"' _ "$ZDP"

# --- bx-decon, partie DECON2
vrai "bx-decon : dp_dry=1 par défaut, 0444" bash -c 'grep -q "static int bx_dp_dry = 1;" "$1" && grep -q "module_param_named(dp_dry, bx_dp_dry, int, 0444);" "$1"' _ "$BX"
vrai "bx-decon : bx_dp_init sans aucun accès (des projections seulement)" bash -c 'b=$(corps "$1" bx_dp_init); [ -n "$b" ] && ! grep -qE "readl|writel|bx_rmw" <<<"$b" && grep -q "devm_ioremap" <<<"$b"' _ "$BX"
vrai "bx-decon : sortie DP seulement si DECON0 n'a ni la fenêtre 4 ni le canal 1" bash -c 'corps "$1" bx_dp_init | grep -q "i == BX_DP_WIN || DECON_WIN_CHMAP(path1, i) == BX_DP_CHAN"' _ "$BX"
vrai "bx-decon : contrôle atomique refusé sous dry, avant tout accès" bash -c 'b=$(corps "$1" bx_dp_check); grep -q "if (!bx_dp_real(priv))" <<<"$b" && ! grep -qE "readl|writel|bx_rmw" <<<"$b" && corps "$1" bx_dp_real | grep -q "READ_ONCE(bx_dp_dry) == 0" && corps "$1" bx_dp_real | grep -q "dp_link_dry(priv->dp_bridge) == 0"' _ "$BX"
vrai "bx-decon : enable : le lien d'abord, DECON2 ensuite, sous bx_dp_real" bash -c 'b=$(corps "$1" bx_dp_enable); a=$(grep -n "bx_dp_real(priv)" <<<"$b" | cut -d: -f1); s=$(grep -n "dp_stream_on(" <<<"$b" | head -1 | cut -d: -f1); d=$(grep -n "bx_dp_decon2_start(" <<<"$b" | cut -d: -f1); [ "$a" -le "$s" ] && [ "$s" -lt "$d" ]' _ "$BX"
vrai "bx-decon : accès DECON2 seulement après dp_running" bash -c 'corps "$1" bx_dp_update | grep -q "if (priv->dp_running" && corps "$1" bx_dp_disable | grep -q "if (priv->dp_running)"' _ "$BX"
vrai "bx-decon : symboles zdp par symbol_get (l'écran ne dépend pas de zdp)" bash -c '[ "$(grep -c "symbol_get(zdp_b1lte_" "$1")" = 3 ] && ! grep -qE "[^_]zdp_b1lte_stream_on\(priv" "$1"' _ "$BX"
vrai "bx-decon : plan de l'écran toujours 1440x3040" bash -c 'corps "$1" bx_pipe_check | grep -q "fb->width != PANEL_W || fb->height != PANEL_H"' _ "$BX"
vrai "bx-decon : sondage : bx_dp_init avant drm_mode_config_reset" bash -c 'b=$(corps "$1" bx_decon_probe); a=$(grep -n "bx_dp_init(priv, path0, path1)" <<<"$b" | cut -d: -f1); r=$(grep -n "drm_mode_config_reset(drm)" <<<"$b" | cut -d: -f1); [ -n "$a" ] && [ "$a" -lt "$r" ]' _ "$BX"
vrai "adresses recoupées avec le relevé (DECON2, VGRFS, DP, SPI 248)" bash -c 'grep -q "DECON2_PHYS\s*0x19050000" "$1" && grep -q "VGRFS_DPP_PHYS\s*0x19026000" "$1" && grep -q "reg = <0x130b0000 0x10000>" "$2" && grep -q "GIC_SPI 248" "$2"' _ "$BX" "$DTSI"

# 0.6, lot M5 (2026-12-14, shell 13) : build-boot est au shell 1 ; tant qu'il
# n'a pas câblé la sortie DP (zdp-b1lte dans son bloc --decon), ces contrôles
# sont des AV, pas des KO (fiche dans docs/versions/06-s13-pret.md)
av=0
if grep -q 'zdp-b1lte' "$ROOT/scripts/build-boot-b1lte.sh"; then
# le bloc --decon de build-boot EXÉCUTÉ (faux make, cp, rm, grep) : les commandes
# telles que le shell les lit (une continuation perdue y coupe une commande)
sed -n '/^DECON_MODS=$/,/^fi$/p' "$ROOT/scripts/build-boot-b1lte.sh" > "$T/bloc-decon.sh"
cat > "$T/faux-decon.sh" <<'X'
make() { echo "make $*" >> "$J"; }
cp() { echo "cp $*" >> "$J"; }
rm() { echo "rm $*" >> "$J"; }
grep() { echo "grep $*" >> "$J"; }
nproc() { echo 4; }
DECON=1 WORK=/w B1LTE=/b KOUT=out-b1 LOG=$J.log MODS=/m
. "$1"
echo "DECON_MODS=$DECON_MODS" >> "$J"
X
J=$T/j-decon bash "$T/faux-decon.sh" "$T/bloc-decon.sh" 2> "$T/e-decon"
vrai "build-boot --decon exécuté : une seule commande par make et cp, sans erreur du shell" bash -c '[ ! -s "$1" ] && [ "$(grep -c "^make " "$2")" = 3 ] && [ "$(grep -c "^cp " "$2")" = 3 ] && ! grep -q "^grep " "$2"' _ "$T/e-decon" "$T/j-decon"
vrai "build-boot --decon : cec et drm_display_helper construits avec drm_dma_helper et backlight" grep -qx "make -j4 O=out-b1 drivers/gpu/drm/drm_dma_helper.ko drivers/video/backlight/backlight.ko drivers/media/cec/core/cec.ko drivers/gpu/drm/display/drm_display_helper.ko" "$T/j-decon"
vrai "build-boot --decon : zdp-b1lte construit (dossier dp entier) avant bx-decon" bash -c 'grep -qx "cp -r /b/dp /w/dp" "$1" && [ "$(grep -n "^make .*M=" "$1" | cut -d: -f2 | tr "\n" "|")" = "make -j4 O=out-b1 M=/w/dp modules|make -j4 O=out-b1 M=/w/decon-module modules|" ]' _ "$T/j-decon"
vrai "build-boot --decon : les six modules copiés ; DECON_MODS dans l'ordre de zdecon" bash -c 'grep -qx "cp out-b1/drivers/video/backlight/backlight.ko out-b1/drivers/gpu/drm/drm_dma_helper.ko out-b1/drivers/media/cec/core/cec.ko out-b1/drivers/gpu/drm/display/drm_display_helper.ko /w/dp/zdp-b1lte.ko /w/decon-module/bx-decon.ko /m/" "$1" && grep -qx "DECON_MODS=backlight.ko cec.ko drm_display_helper.ko drm_dma_helper.ko zdp-b1lte.ko bx-decon.ko" "$1" && grep -qx "rm -rf /w/decon-module /w/dp" "$1"' _ "$T/j-decon"
vrai "build-boot : drm_display_helper par notre symbole DRM_ZTOS_B1LTE_DISPLAY (--decon), contrôlé après olddefconfig" bash -c 'grep -qx "	cfg --module DRM_ZTOS_B1LTE_DISPLAY" "$1" && grep -q "for s in DRM_ZTOS_B1LTE_DISPLAY=m DRM_DISPLAY_HELPER=m DRM_DISPLAY_DP_HELPER=y DRM_BRIDGE_CONNECTOR=y CEC_CORE=m; do" "$1"' _ "$ROOT/scripts/build-boot-b1lte.sh"
vrai "build-boot et zdecon : cec, drm_display_helper, drm_dma_helper, zdp-b1lte, puis bx-decon" bash -c 'grep -q "DECON_MODS=\"backlight.ko cec.ko drm_display_helper.ko drm_dma_helper.ko zdp-b1lte.ko bx-decon.ko\"" "$1" && [ "$(grep -o "^		charge [a-z0-9_-]*" "$2" | tr -d "\t" | tr "\n" ,)" = "charge backlight,charge cec,charge drm_display_helper,charge drm_dma_helper,charge zdp-b1lte," ]' _ "$ROOT/scripts/build-boot-b1lte.sh" "$ROOT/kernel/beyond1lte/zdecon-b1lte.sh"
else
	for x in "bloc --decon exécuté" "cec et drm_display_helper construits" "zdp-b1lte construit avant bx-decon" \
		"les six modules copiés" "DRM_ZTOS_B1LTE_DISPLAY" "ordre de zdecon"; do
		av=$((av + 1)); echo "AV  build-boot : $x (pas encore câblé par le shell 1)"
	done
fi
vrai "bx-decon : la sortie DP seulement avec BX_DECON_DP (include, paramètre, bloc ; fonction vide sinon)" bash -c '
	grep -B1 "^#include \"../dp/zdp-b1lte.h\"" "$1" | grep -q "^#ifdef BX_DECON_DP" &&
	grep -B1 "^static int bx_dp_dry = 1;" "$1" | grep -q "^#ifdef BX_DECON_DP" &&
	[ "$(grep -c "^#ifdef BX_DECON_DP" "$1")" = 3 ] && grep -q "^#endif /\* BX_DECON_DP \*/" "$1" &&
	grep -q "^ccflags-\$(BX_DECON_DP) += -DBX_DECON_DP" "$2"' _ "$BX" "$KB/decon/Kbuild"
vrai "zdecon : cec et drm_display_helper seulement si zdp-b1lte.ko est dans le BOOT" bash -c '
	[ "$(grep -c "if \[ -e \"\$ZD_MOD/zdp-b1lte.ko\" \]; then" "$1")" = 2 ]' _ "$KB/zdecon-b1lte.sh"
# --- nœud DT
vrai "dtsi DP : disabled, inclus par aucun profil, pas d'état pinctrl default" bash -c 'grep -q "status = \"disabled\";" "$1" && ! grep -q "pinctrl-names = \"default\"" "$1" && grep -q "pinctrl-names = \"actif\"" "$1" && ! grep -q "beyond1lte-dp.dtsi" "$2"' _ "$DTSI" "$ROOT/scripts/build-boot-b1lte.sh"
DTC=$WORK/linux-7.3.7/out-b1/scripts/dtc/dtc; [ -x "$DTC" ] || DTC=$(command -v dtc || true)
INC=$WORK/linux-7.3.7/include
if [ -n "$DTC" ] && [ -d "$INC/dt-bindings" ]; then
	cat > "$T/e.dts" <<'X'
/dts-v1/;
#include <dt-bindings/interrupt-controller/arm-gic.h>
#include <dt-bindings/gpio/gpio.h>
#include "exynos-pinctrl.h"
#define CLK_GOUT_CMU_FSYS0_DPGTC 1
/ {
	#address-cells = <2>; #size-cells = <1>; interrupt-parent = <&gic>;
	soc: soc@0 {
		compatible = "simple-bus"; ranges = <0x0 0x0 0x0 0x20000000>;
		#address-cells = <1>; #size-cells = <1>;
		gic: interrupt-controller@10101000 { reg = <0x10101000 0x1000>; interrupt-controller; #interrupt-cells = <3>; };
		cmu_top: clock-controller@1a240000 { reg = <0x1a240000 0x8000>; #clock-cells = <1>; };
		usbdrd_phy: phy@10b00000 { reg = <0x10b00000 0x200>; #phy-cells = <1>; };
		pinctrl_peric0: pinctrl@10430000 {
			reg = <0x10430000 0x1000>;
			gpg0: gpg0-gpio-bank { gpio-controller; #gpio-cells = <2>; };
			gpg1: gpg1-gpio-bank { gpio-controller; #gpio-cells = <2>; };
			gpg4: gpg4-gpio-bank { gpio-controller; #gpio-cells = <2>; };
		};
	};
};
#include "exynos9820-beyond1lte-dp.dtsi"
X
	vrai "dtsi DP : dtc sans avertissement, nœud disabled" bash -c 'cpp -nostdinc -undef -x assembler-with-cpp -I "$1" -I "$2" -I "$5" "$3/e.dts" > "$3/e.pp" && out=$("$4" -I dts -O dtb -o "$3/e.dtb" "$3/e.pp" 2>&1) && [ -z "$out" ] && "$4" -I dtb -O dts "$3/e.dtb" 2>/dev/null | grep -A14 "displayport@130b0000" | grep -q "status = \"disabled\""' _ "$INC" "$KB" "$T" "$DTC" "$WORK/linux-7.3.7/arch/arm64/boot/dts/exynos"
else
	echo "--  dtc ou include absent : dtsi non compilé"
fi

if [ $COMPILER = 1 ]; then
	K=$WORK/linux-7.3.7
	if [ -f "$K/out-b1/.config" ]; then
		# la disposition de build-boot-b1lte.sh : decon-module/ et dp/zdp-b1lte.h seul
		mkdir -p "$T/kb/dp" && cp -r "$KB/dp" "$T/kb/zdp" && cp -r "$KB/decon" "$T/kb/decon" && cp "$KB/dp/zdp-b1lte.h" "$T/kb/dp/"
		mkdir -p "$T/sans" && cp -r "$KB/decon" "$T/sans/decon"
		for m in zdp decon; do
			vrai "compilation de $m seul (W=1, aucun avertissement du compilateur)" bash -c '
				cd "$1" && out=$(ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- make -s O=out-b1 M="$2" BX_DECON_DP=y KBUILD_MODPOST_WARN=1 W=1 -j"$(nproc)" modules 2>&1)
				! grep -v "modpost" <<<"$out" | grep -q "warning:\|error:" && ls "$2"/*.ko' _ "$K" "$T/kb/$m"
		done
		vrai "bx-decon sans BX_DECON_DP, sans le dossier dp : compilé, ni dp_dry ni drm_bridge_connector_init" bash -c '
			cd "$1" && out=$(ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- make -s O=out-b1 M="$2" KBUILD_MODPOST_WARN=1 W=1 -j"$(nproc)" modules 2>&1)
			! grep -v "modpost" <<<"$out" | grep -q "warning:\|error:" && ! modinfo -F parm "$2/bx-decon.ko" | grep -q "^dp_dry:" &&
			! aarch64-linux-gnu-nm -u "$2/bx-decon.ko" | grep -q drm_bridge_connector_init' _ "$K" "$T/sans/decon"
		vrai "modules : dry et dp_dry, alias exynos9820-dp, bx-decon sans symbole zdp" bash -c 'modinfo -F parm "$1/zdp/zdp-b1lte.ko" | grep -q "^dry:" && modinfo -F alias "$1/zdp/zdp-b1lte.ko" | grep -q "samsung,exynos9820-dp" && modinfo -F parm "$1/decon/bx-decon.ko" | grep -q "^dp_dry:" && ! aarch64-linux-gnu-nm -u "$1/decon/bx-decon.ko" | grep -q zdp' _ "$T/kb"
	else
		echo "--  compilation sautée : $K/out-b1/.config absent"
	fi
fi

echo "test-dp-b1lte : $ok OK, $ko KO, $av AV"
echo "== $ok OK, $ko KO, $av AV"
[ $ko = 0 ]
