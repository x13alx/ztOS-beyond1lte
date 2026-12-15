# Contrôles du correctif 0502 (ZrnDevTest intégré à Paramètres), lus par
# test-parametres-06.sh (check, $ZS, $Z y sont définis).
echo "== 0502 : ZrnDevTest intégré"
ZD=$Z/settings/devpages.h
check "0502 : settings/devpages.h inclus après passcodepage.h" bash -c \
	'grep -A1 "^#include \"passcodepage.h\"" "$1" | grep -q "^#include \"devpages.h\""' _ "$ZS"
check "0502 : quatre pages neuves, nommées pour --render" bash -c \
	'for p in "dev-system\", PAGE_DEV_SYSTEM" "dev-sensors\", PAGE_DEV_SENSORS" "dev-hardware\", PAGE_DEV_HARDWARE" "dev-journal\", PAGE_DEV_JOURNAL"; do grep -qF "{ \"$p }" "$1" || exit 1; done' _ "$ZS"
check "0502 : plus aucun lancement de zrndevtest ; ACT_DEV_OPEN_TEST gardé pour les numéros" bash -c \
	'! grep -q "system(\"zrndevtest" "$1" && ! grep -q "ACT_DEV_OPEN_TEST, 0)" "$1" && grep -q "^	ACT_DEV_OPEN_TEST,	" "$1"' _ "$ZS"
check "0502 : ACT_DEV_LOG après les actions de 0501, et une liste (is_picker)" bash -c \
	'sed -n "/^enum action {/,/^};/p" "$1" | tr -d "\n" | grep -q "ACT_UI_SOUNDS,	*ACT_DEV_LOG," &&
	 sed -n "/^static bool is_picker(/,/^}\$/p" "$1" | grep -q "case ACT_DEV_LOG:"' _ "$ZS"
check "0502 : les options pour les développeurs ouvrent les quatre pages" bash -c \
	'b=$(sed -n "/^static double draw_devopts(cairo_t \*cr) {\$/,/^}\$/p" "$1"); for p in PAGE_DEV_SYSTEM PAGE_DEV_SENSORS PAGE_DEV_HARDWARE PAGE_DEV_JOURNAL; do grep -q "ACT_OPEN_PAGE, $p);" <<< "$b" || exit 1; done' _ "$ZS"
check "0502 : rien en double avec les mesures (ni mémoire ni charge sur « système », ni batterie ni chaleur sur « capteurs »)" bash -c \
	'! sed -n "/^static double draw_dev_system(/,/^}\$/p" "$1" | grep -q "\"Memory\"\|\"Load\"" &&
	 ! sed -n "/^static double draw_dev_sensors(/,/^}\$/p" "$1" | grep -q "hw_battery\|thermal_zone\|\"Charger\""' _ "$ZD"
check "0502 : un seul lecteur de journal, arrêté au retour et en quittant ses pages" bash -c \
	'[ "$(grep -c "execl(\"/bin/sh\"" "$1")" = 1 ] &&
	 sed -n "/^static bool back(/,/^}\$/p" "$2" | grep -A2 "if (devp_page(zmc.page))" | grep -q "devp_log_stop();" &&
	 sed -n "/^static void arrived(/,/^}\$/p" "$2" | grep -A1 "if (devp_page(page)) devp_arrived(page);" | grep -q "else devp_log_stop();"' _ "$ZD" "$ZS"
check "0502 : le minuteur des capteurs s'arrête hors de sa page (un seul minuteur par appli)" bash -c \
	'sed -n "/^static void devp_sensors_tick(/,/^}\$/p" "$1" | grep -q "zmc_every(0, NULL);"' _ "$ZD"
check "0502 : lecture seule (la seule écriture est « watch » vers ztoscsf-sensord)" bash -c \
	'[ "$(grep -c "O_WRONLY" "$1")" = 1 ] && ! grep -q "fopen([^)]*\"w\|system(\"\|popen(" "$1"' _ "$ZD"
check "0502 : tout chemin du matériel passe par ZT_HW_ROOT (banc et téléphone)" bash -c \
	'! grep -n "\"/\(sys\|proc\|run\|dev\)/" "$1" | grep -v "ZT_HW_ROOT \"/\|define ZT_DT_MODEL" | grep -q .' _ "$ZD"
check "0502 : l'animation n'est pas reprise (étude, 5.6)" bash -c '! grep -qi "turnstile\|PAGE_DEV_ANIM" "$1"' _ "$ZD"
check "0502 : plus de texte mort de ZrnDevTest dans les tables (les lignes retirées de Paramètres)" bash -c \
	'for t in "measurements, ZrnDevTest, developer tests, resource monitor" "logs, sensors, hardware, animations" "logs, sensors and system state"; do
		! grep -qF "{ \"$t\"," "$1" && ! grep -qF "{ \"$t\"," "$2" || exit 1; done' _ "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
for t in "measurements, system, sensors, hardware, logs, developer tests" "kernel, model, uptime, storage, session" \
		"light, motion, pressure, proximity, live" "the journal, the kernel's and the shell's, as they are written" \
		"The memory, the load, the battery and the temperatures are on the measurements page." \
		"The battery, the temperatures and the clocks are on the measurements page." \
		"Battery gauge" "present" "Log" "System journal" "Kernel log" "Shell log" "no readings" "no input device"; do
	check "0502 : « $t » en français et en allemand" bash -c \
		'grep -qF "{ \"$1\", \"" "$2/core/ztlang-fr.h" && grep -qF "{ \"$1\", \"" "$2/core/ztlang-de.h"' _ "$t" "$Z"
done
# (2026-12-14 : 0502 se servait de ZT_DT_MODEL, que seul le banc définit par -D ;
# l'image ne compilait plus. Toute macro ZT_ de devpages.h a sa valeur par défaut.)
check "0502 : devpages.h compile sans les -D du banc (ZT_DT_MODEL et ZT_HW_ROOT ont une valeur par défaut avant usage)" bash -c \
	'grep -q "^#ifndef ZT_DT_MODEL" "$1" && grep -q "^#define ZT_HW_ROOT" "$2" &&
	 [ "$(grep -n "^#include \"devpages.h\"" "$2" | cut -d: -f1)" -gt "$(grep -n "^#define ZT_HW_ROOT" "$2" | head -1 | cut -d: -f1)" ]' _ "$ZD" "$ZS"
