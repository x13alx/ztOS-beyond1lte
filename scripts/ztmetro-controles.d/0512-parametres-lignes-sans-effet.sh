# shellcheck shell=bash
# Contrôles du correctif 0512 (shell 5) : trois réglages sans effet retirés de Paramètres.
ZS=$Z/settings/ztsettings.c
absent "0512 : plus d'interrupteur « Battery Saver mode »" 'ACT_BATTERY_SAVER, 0);' "$ZS"
absent "0512 : plus de « battery saver on/off » sur la ligne de la page système" 'battery_saver ? \(ZT_(\)\?"battery saver on"' "$ZS"
absent "0512 : plus de choix « Navigation bar widget size »" 'picker(cr, y, "Navigation bar widget size"' "$ZS"
absent "0512 : plus de choix « ZRAM compression algorithm »" 'picker(cr, y, "ZRAM compression algorithm"' "$ZS"
check "0512 : la page batterie garde la charge rapide (0507) et les informations" bash -c \
	'b=$(sed -n "/^static double draw_battery(/,/^}\$/p" "$1");
	 grep -qF "wit_draw_fast_charge(cr, y);" <<< "$b" && grep -qF "\"Battery information\"" <<< "$b"' _ "$ZS"
