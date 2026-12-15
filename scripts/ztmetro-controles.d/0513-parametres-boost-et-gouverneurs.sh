# shellcheck shell=bash
# Contrôles du correctif 0513 (shell 5) : plus d'entrée vers le boost ; gouverneurs en lecture seule.
ZS=$Z/settings/ztsettings.c
absent "0513 : plus d'entrée « Dynamic Boost System » (aucune page ne l'ouvre)" 'ACT_OPEN_PAGE, PAGE_BOOST)' "$ZS"
absent "0513 : le gouverneur du processeur n'a plus de zone de toucher" 'ACT_CPU_GOVERNOR, 0)' "$ZS"
absent "0513 : le gouverneur du GPU n'a plus de zone de toucher" 'ACT_GPU_GOVERNOR, 0)' "$ZS"
absent "0513 : plus de « tap to switch »" '"[A-Za-z]* Governor (tap to switch)"' "$ZS"
check "0513 : les gouverneurs restent montrés (gov_shown), « no driver » sans pilote" bash -c \
	'[ "$(grep -c "zmc_text(cr, gov_shown(app\.\(cpu\|gpu\)_gov), FONT_SEMILIGHT" "$1")" = 2 ] &&
	 [ "$(grep -c "zmc_text(cr, ZT_(\"no driver\"), FONT_SEMILIGHT, 22" "$1")" -ge 2 ]' _ "$ZS"
