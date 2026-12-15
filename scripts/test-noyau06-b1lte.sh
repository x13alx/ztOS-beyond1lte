#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6
#
# test-noyau06-b1lte : nos correctifs du noyau pour la 0.6
# (kernel/beyond1lte/noyau-06) et corrige_noyau06 de build-boot-b1lte.sh,
# rejouée telle quelle (entre ses marques).
#
#   A. la fonction, sur un petit arbre : application, marques, une seule
#      fois, refus d'une autre version, refus d'une source qui a bougé.
#   B. (--config, environ 1 min) la configuration, sur une copie de l'arbre
#      par liens durs (l'arbre de construction n'est pas touché) :
#      B1 le .config réel (KCFG, celui du dernier BOOT) passé à olddefconfig
#         sans puis avec la série : identique, à la seule ligne
#         « # CONFIG_DRM_ZTOS_B1LTE_DISPLAY is not set » près : le BOOT de la
#         0.5.2, qui ne demande pas le symbole, n'en est pas changé ;
#      B2 les ponts et dalles du defconfig qui tiennent ces aides retirés :
#         sans notre symbole, drm_display_helper disparaît ; avec lui
#         (cfg --module, comme build-boot --decon), il est là, en module, avec
#         les aides DP, le connecteur de pont et cec.
#
# Usage : bash scripts/test-noyau06-b1lte.sh [--config]
#   SRCB  arbre de construction (défaut ~/src/b1-build/linux-7.3.7)
#   KCFG  .config de référence (défaut $SRCB/out-b1/.config)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SERIE=$ROOT/kernel/beyond1lte/noyau-06
BB=$ROOT/scripts/build-boot-b1lte.sh
SRCB=${SRCB:-$HOME/src/b1-build/linux-7.3.7}
KCFG=${KCFG:-$SRCB/out-b1/.config}
ok=0 ko=0
vrai() { local nom=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok+1)); echo "OK  $nom"; else ko=$((ko+1)); echo "KO  $nom"; fi; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

# 0.6, lot M5 (2026-12-14, shell 13) : la fonction est dans
# kernel/beyond1lte/noyau-06/corrige-noyau06.sh ; build-boot (shell 1) la lit
# par « . » et l'appelle une fois. Tant qu'il ne l'a pas câblée : AV, pas KO.
av=0
sed -n '/^# >>> noyau06$/,/^# <<< noyau06$/p' "$SERIE/corrige-noyau06.sh" > "$T/f.sh"
vrai "corrige-noyau06.sh : corrige_noyau06 entre ses marques" test -s "$T/f.sh"
if grep -q 'corrige-noyau06.sh' "$BB"; then
	vrai "build-boot : lit corrige-noyau06.sh, appelle corrige_noyau06 une fois" bash -c '[ "$(grep -c "^corrige_noyau06 \"\$SRC\" \"\$B1LTE/noyau-06\" || exit 1$" "$1")" = 1 ]' _ "$BB"
else
	av=$((av + 1)); echo "AV  build-boot n'appelle pas encore corrige_noyau06 (fiche du shell 13 pour le shell 1)"
fi
. "$T/f.sh"
export -f corrige_noyau06

# A. un petit arbre : les seuls fichiers que la série touche, vierges
mini() {
	rm -rf "${T:?}/mini"
	for f in $(grep -h '^+++ b/' "$SERIE"/0*.patch | cut -c7-); do
		mkdir -p "$T/mini/$(dirname "$f")"; cp "$SRCB/$f" "$T/mini/$f" 2>/dev/null || cp "$HOME/src/linux-7.3.7/$f" "$T/mini/$f"
	done
}
mini
vrai "A1 la série s'applique à l'arbre vierge, une marque par correctif" bash -c 'corrige_noyau06 "$1" "$2" && for p in "$2"/0*.patch; do [ "$(cat "$1/.ztos-06-$(basename "$p" .patch)")" = "$(sha256sum < "$p" | cut -d" " -f1)" ] || exit 1; done' _ "$T/mini" "$SERIE"
cp -r "$T/mini" "$T/mini1"
vrai "A2 relancée : rien ne change (une seule fois)" bash -c 'corrige_noyau06 "$1" "$2" && diff -r "$1" "$3"' _ "$T/mini" "$SERIE" "$T/mini1"
vrai "A3 le symbole est dans le Kconfig, hors du bloc « if DRM_DISPLAY_HELPER »" bash -c 'sed -n "/^endif # DRM_DISPLAY_HELPER/,\$p" "$1" | grep -q "^config DRM_ZTOS_B1LTE_DISPLAY$"' _ "$T/mini/drivers/gpu/drm/display/Kconfig"
p1=$(ls "$SERIE"/0*.patch | head -1); m1=$T/mini/.ztos-06-$(basename "$p1" .patch)
echo autre > "$m1"
vrai "A4 marque d'une autre version : refus" bash -c '! corrige_noyau06 "$1" "$2"' _ "$T/mini" "$SERIE"
mini
echo "# bougé" >> "$T/mini/drivers/gpu/drm/display/Kconfig"
sed -i '1d' "$T/mini/drivers/gpu/drm/display/Kconfig"
vrai "A5 source qui a bougé (sans marque) : refus, rien d'écrit" bash -c 'cp "$1/drivers/gpu/drm/display/Kconfig" "$1/k0"; ! corrige_noyau06 "$1" "$2" && cmp -s "$1/k0" "$1/drivers/gpu/drm/display/Kconfig" && ! ls "$1"/.ztos-06-* ' _ "$T/mini" "$SERIE"

if [ "${1:-}" = --config ]; then
	[ -f "$KCFG" ] || { echo "KO  $KCFG absent"; exit 1; }
	# copie par liens durs, sans les sorties : patch remplace les fichiers qu'il
	# touche (nouvel inœud), l'arbre de construction reste tel quel
	# (même système de fichiers que l'arbre : à côté de lui, effacée à la fin)
	K=$(mktemp -d -p "$(dirname "$SRCB")" ztos-test-noyau06.XXXXXX)
	trap 'rm -rf "${T:?}" "${K:?}"' EXIT
	(cd "$SRCB" && find . -mindepth 1 -maxdepth 1 ! -name 'out-*' ! -name '.ztos-06-*' -exec cp -al {} "$K/" \;) ||
		{ echo "KO  copie par liens durs de $SRCB"; exit 1; }
	[ -x "$K/scripts/config" ] && [ "$(stat -c %i "$K/Makefile")" = "$(stat -c %i "$SRCB/Makefile")" ] ||
		{ echo "KO  copie par liens durs incomplète"; exit 1; }
	avant=$(sha256sum "$SRCB/drivers/gpu/drm/display/Kconfig" | cut -d' ' -f1)
	mk() { make -s -C "$K" ARCH=arm64 O="$1" olddefconfig > "$1.log" 2>&1 || { echo "KO  olddefconfig ($1)"; cat "$1.log"; exit 1; }; }
	cfgk() { "$K/scripts/config" --file "$1/.config" "${@:2}"; }
	# sans la série
	mkdir -p "$T/o0" "$T/o0b" && cp "$KCFG" "$T/o0/.config"
	ret=$(cd "$K" && ls .ztos-06-* 2>/dev/null)
	[ -z "$ret" ] || echo "    (l'arbre porte déjà : $ret)"
	if [ -z "$ret" ]; then mk "$T/o0"; fi
	# B2 sans la série : les tenants retirés
	TENANTS="DRM_CDNS_MHDP8546 DRM_PANEL_EDP DRM_PANEL_SAMSUNG_ATNA33XC20 DRM_PARADE_PS8640 DRM_TI_SN65DSI86 \
		DRM_TOSHIBA_TC358767 DRM_I2C_ADV7511 DRM_ITE_IT6263 DRM_ITE_IT66121 DRM_LONTIUM_LT9611 \
		DRM_PANEL_ILITEK_ILI9882T DRM_PANEL_NOVATEK_NT37801 DRM_PANEL_RAYDIUM_RM692E5 DRM_PANEL_VISIONOX_VTDR6130"
	cp "$T/o0/.config" "$T/o0b/.config"; for s in $TENANTS; do cfgk "$T/o0b" --disable "$s"; done; mk "$T/o0b"
	# avec la série
	corrige_noyau06 "$K" "$SERIE" || { echo "KO  la série sur la copie"; exit 1; }
	vrai "B0 la série appliquée à la copie : fichiers patchés détachés (nouvel inœud)" bash -c 'for f in $(grep -h "^+++ b/" "$3"/0*.patch | cut -c7-); do [ "$(stat -c %i "$1/$f")" != "$(stat -c %i "$2/$f")" ] || exit 1; done' _ "$K" "$SRCB" "$SERIE"
	vrai "B0 l'arbre de construction n'est pas touché (Kconfig, aucune marque)" bash -c '[ "$(sha256sum "$1/drivers/gpu/drm/display/Kconfig" | cut -d" " -f1)" = "$2" ] && ! ls "$1"/.ztos-06-*' _ "$SRCB" "$avant"
	mkdir -p "$T/o1" "$T/o1b" "$T/o1c"; cp "$KCFG" "$T/o1/.config"; mk "$T/o1"
	diff "$T/o0/.config" "$T/o1/.config" > "$T/d1"
	vrai "B1 .config réel : identique avec la série, à la ligne « is not set » du symbole près" bash -c '[ -z "$(grep "^[<>]" "$1" | grep -vx "> # CONFIG_DRM_ZTOS_B1LTE_DISPLAY is not set")" ] && grep -qx "> # CONFIG_DRM_ZTOS_B1LTE_DISPLAY is not set" "$1"' _ "$T/d1"
	[ -s "$T/d1" ] && echo "    diff B1 : $(grep -c '^[<>]' "$T/d1") ligne(s)"
	vrai "B1 .config réel : aucun module ni option de plus (CONFIG_*=y|m identiques)" bash -c 'diff <(grep -E "^CONFIG_.*=" "$1" | sort) <(grep -E "^CONFIG_.*=" "$2" | sort)' _ "$T/o0/.config" "$T/o1/.config"
	vrai "B2 sans notre symbole, les tenants retirés : drm_display_helper disparaît" bash -c '! grep -q "^CONFIG_DRM_DISPLAY_HELPER=" "$1"' _ "$T/o0b/.config"
	cp "$T/o0b/.config" "$T/o1b/.config"; cfgk "$T/o1b" --module DRM_ZTOS_B1LTE_DISPLAY; mk "$T/o1b"
	vrai "B2 avec notre symbole (--module) : DISPLAY_HELPER=m, DP_HELPER=y, BRIDGE_CONNECTOR=y, CEC_CORE=m" bash -c 'for s in DRM_ZTOS_B1LTE_DISPLAY=m DRM_DISPLAY_HELPER=m DRM_DISPLAY_DP_HELPER=y DRM_BRIDGE_CONNECTOR=y CEC_CORE=m; do grep -qx "CONFIG_$s" "$1" || { echo "manque $s"; exit 1; }; done' _ "$T/o1b/.config"
	vrai "B2 rien d'autre n'entre dans le noyau (aucun =y nouveau hors aides de drm_display_helper)" bash -c 'diff <(grep -E "^CONFIG_.*=y" "$1" | sort) <(grep -E "^CONFIG_.*=y" "$2" | sort) | grep "^>" | grep -vE "CONFIG_DRM_(DISPLAY|BRIDGE_CONNECTOR)|CONFIG_CEC_" | grep -q . && exit 1 || exit 0' _ "$T/o0b/.config" "$T/o1b/.config"
	cp "$KCFG" "$T/o1c/.config"; cfgk "$T/o1c" --module DRM_ZTOS_B1LTE_DISPLAY; mk "$T/o1c"
	vrai "B3 .config réel + le symbole (BOOT 0.6 --decon) : seule la ligne du symbole change" bash -c '[ -z "$(diff "$1" "$2" | grep "^[<>]" | grep -vE "^[<>] (# )?CONFIG_DRM_ZTOS_B1LTE_DISPLAY")" ]' _ "$T/o0/.config" "$T/o1c/.config"
fi

echo "test-noyau06-b1lte : $ok OK, $ko KO, $av AV"
echo "== $ok OK, $ko KO, $av AV"
[ $ko = 0 ]
