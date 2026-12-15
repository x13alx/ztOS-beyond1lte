# Contrôles du correctif 0501 (page « sons système »), lus par
# test-parametres-06.sh (check, fn, $ZS, $Z y sont définis).
echo "== 0501 : page « sons système »"
check "0501 : PAGE_SOUNDS à la fin des pages, nommée « sounds » pour --render" bash -c \
	'grep -q "^	PAGE_SOUNDS,	" "$1" && grep -qF "{ \"sounds\", PAGE_SOUNDS }" "$1" && grep -qF "case PAGE_SOUNDS: return draw_sounds(cr);" "$1"' _ "$ZS"
check "0501 : les quatre actions neuves après ACT_SERIAL_CONSOLE (les numéros connus dehors ne bougent pas)" bash -c \
	'sed -n "/^enum action {/,/^};/p" "$1" | tr -d "\n" | grep -q "ACT_SERIAL_CONSOLE,.*ACT_LOCK_SOUND,	*ACT_SHUTTER_SOUND,	*ACT_BATTERY_SOUND,	*ACT_UI_SOUNDS,"' _ "$ZS"
check "0501 : la page réunit les trois listes et les cinq interrupteurs" bash -c \
	'b=$(sed -n "/^static double draw_sounds(cairo_t \*cr) {\$/,/^}\$/p" "$1"); for t in "\"Notification sound\"" "\"Cable sound\"" "\"Boot sound\"" "\"Keyboard sounds\", app.key_sound, ACT_KEY_SOUND" "\"Lock and unlock\", app.lock_sound, ACT_LOCK_SOUND" "\"Screenshot and camera shutter\", app.shutter_sound, ACT_SHUTTER_SOUND" "\"Low battery\", app.battery_sound, ACT_BATTERY_SOUND" "\"Menus and copying\", app.ui_sounds, ACT_UI_SOUNDS"; do grep -qF -- "$t" <<< "$b" || exit 1; done' _ "$ZS"
check "0501 : « sonneries + sons » ouvre la page, sans plus de liste de sons" bash -c \
	'b=$(sed -n "/^static double draw_audio(cairo_t \*cr) {\$/,/^}\$/p" "$1"); grep -qF "ACT_OPEN_PAGE, PAGE_SOUNDS);" <<< "$b" && ! grep -q "ACT_NOTIFY_SOUND\|ACT_CABLE_SOUND" <<< "$b"' _ "$ZS"
check "0501 : le son de démarrage n'est plus sous le thème" bash -c \
	'! sed -n "/^static double draw_theme(cairo_t \*cr) {\$/,/^}\$/p" "$1" | grep -q "ACT_BOOT_SOUND"' _ "$ZS"
check "0501 : les sons du clavier ne sont plus sur la page du clavier" bash -c \
	'! sed -n "/^static double draw_keyboard(cairo_t \*cr) {\$/,/^}\$/p" "$1" | grep -q "ACT_KEY_SOUND"' _ "$ZS"
check "0501 : quatre clés neuves lues (allumées sauf « off » ou « 0 ») et écrites (N_KEYS = 38, 39 avec 0503)" bash -c \
	'for k in lock_sound shutter_sound battery_sound ui_sounds; do grep -qF "strcmp(key, \"$k\") == 0" "$1" || exit 1; done; grep -q "enum { N_KEYS = 3[89] + N_HAPTIC_GROUPS };" "$1" && grep -qF "{ \"lock_sound\", \"shutter_sound\", \"battery_sound\", \"ui_sounds\" }" "$1" && grep -qF "keys[34 + i + N_HAPTIC_GROUPS].key = families[i];" "$1"' _ "$ZS"
check "0501 : allumées par défaut" grep -qF '.lock_sound = true, .shutter_sound = true, .battery_sound = true, .ui_sounds = true,' "$ZS"
check "0501 : ces clés sont dites au shell (pas exclues de shell_sum)" bash -c \
	'! sed -n "/^static uint64_t shell_sum(/,/^}\$/p" "$1" | grep -q "lock_sound\|shutter_sound\|battery_sound\|ui_sounds"' _ "$ZS"
check "0501 : retour vers « sonneries + sons », le son écouté s'arrête" bash -c \
	'sed -n "/^static bool back(/,/^}\$/p" "$1" | grep -A3 "zmc.page == PAGE_SOUNDS" | tr -d "\n" | grep -q "ringtone_stop();.*zmc_go(PAGE_AUDIO, -1);"' _ "$ZS"
check "0501 : le son écouté n'est pas coupé en arrivant sur la page" grep -qF 'if (page != PAGE_AUDIO && page != PAGE_SOUNDS) ringtone_stop();' "$ZS"
for t in "system sounds" "notification, cable, startup, keyboard, lock" "Lock and unlock" "Screenshot and camera shutter" \
		"Low battery" "Menus and copying" "These sounds play at the ringer's volume, and not at all with the ringer at zero."; do
	check "0501 : « $t » en français et en allemand" bash -c \
		'grep -qF "{ \"$1\", \"" "$2/core/ztlang-fr.h" && grep -qF "{ \"$1\", \"" "$2/core/ztlang-de.h"' _ "$t" "$Z"
done
