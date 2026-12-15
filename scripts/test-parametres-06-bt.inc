# Contrôles du correctif 0503 (pages Bluetooth sur zbt), lus par
# test-parametres-06.sh (check, $ZS, $Z y sont définis).
echo "== 0503 : pages Bluetooth sur zbt"
ZB=$Z/settings/btpage.h
check "0503 : Paramètres ne lance plus bluetoothctl (seuls des commentaires le nomment)" bash -c \
	'! grep -hn "bluetoothctl" "$1" "$2" | grep -v "^[0-9]*:\s*/\?\*\|it was bluetoothctl" | grep -q .' _ "$ZS" "$ZB"
check "0503 : btpage.h inclus là où était l'ancien code (après config_save)" bash -c \
	'[ "$(grep -n "^#include \"btpage.h\"" "$1" | cut -d: -f1)" -gt "$(grep -n "^static void config_save(void) {" "$1" | cut -d: -f1)" ]' _ "$ZS"
check "0503 : zbt ouvert une fois, avec notre agent (pas l'agent par défaut : il reviendra au shell)" bash -c \
	'[ "$(grep -c "zbt_ouvrir(" "$1")" = 1 ] && grep -q "zbt_ouvrir(&BT_CALLBACKS, NULL, ZBT_AGENT);" "$1" && ! grep -q "ZBT_AGENT_DEFAUT" "$1"' _ "$ZB"
check "0503 : le Makefile lie zbt/bt.c et libsystemd à ztsettings" bash -c \
	'grep -qF "settings/ztsettings.c zbt/bt.c \$(CORE)" "$1" && grep -q "pkg-config --libs fontconfig libsystemd" "$1"' _ "$Z/Makefile"
check "0503 : sans nom masqués sauf demande (ZBT_L_SANS_NOM selon bt_unnamed), leur nombre dit" bash -c \
	'grep -q "zbt_liste(bt.z, list, BT_ROWS, app.bt_unnamed ? ZBT_L_SANS_NOM : 0)" "$1" && grep -q "zbt_sans_nom(bt.z)" "$1"' _ "$ZB"
check "0503 : bt_unnamed gardé (lu, écrit, N_KEYS = 39), pas dit au shell" bash -c \
	'grep -qF "strcmp(key, \"bt_unnamed\") == 0" "$1" && grep -qF "enum { N_KEYS = 39 + N_HAPTIC_GROUPS };" "$1" &&
	 grep -qF "keys[38 + N_HAPTIC_GROUPS].key = \"bt_unnamed\";" "$1" &&
	 sed -n "/^static uint64_t shell_sum(/,/^}\$/p" "$1" | grep -q "bt_unnamed"' _ "$ZS"
check "0503 : un toucher ouvre la page de l'appareil (Q4) ; l'appui long garde le menu (Q5)" bash -c \
	'grep -A6 "case ACT_BT_DEVICE:" "$1" | grep -q "zmc_go(PAGE_BT_DEVICE, 1);" &&
	 grep -q "bt.menu = arg;" "$2"' _ "$ZB" "$ZS"
check "0503 : oublier vaut pour tout appareil connu (deux entrées au menu, bouton sur la page)" bash -c \
	'grep -q "zmc_menu(cr, menu_at, items, 2, ACT_BT_MENU, ACT_BT_MENU_CLOSE);" "$1" && grep -q "\"forget this device\", ACT_BT_DETAIL, 1);" "$1"' _ "$ZB"
check "0503 : « oublié » seulement sur l'issue ZBT_OK de bluetoothd" bash -c \
	'sed -n "/^static void bt_on_outcome(/,/^}\$/p" "$1" | sed -n "/if (issue == ZBT_OK) {/,/return;/p" | grep -q "case ZBT_OP_OUBLIER:"' _ "$ZB"
check "0503 : « appairé, connexion impossible » distinct de « appairage impossible »" bash -c \
	'grep -q "could not pair with %.60s: %s" "$1" && grep -q "paired with %.60s, but could not connect: %s" "$1"' _ "$ZB"
check "0503 : plus de « Now discoverable » (0126 : jamais visible)" bash -c '! grep -q "Now discoverable" "$1" "$2"' _ "$ZS" "$ZB"
check "0503 : la recherche s'arrête quand on quitte la liste, et avant un appairage" bash -c \
	'sed -n "/^static void bt_arrived(/,/^}\$/p" "$1" | grep -q "zbt_rechercher(bt.z, false);" &&
	 sed -n "/^static void bt_act(/,/^}\$/p" "$1" | grep -q "if (bt.e.recherche) zbt_rechercher(bt.z, false);"' _ "$ZB"
check "0503 : un seul minuteur, arrêté hors des pages Bluetooth" bash -c \
	'sed -n "/^static void bt_tick(/,/^}\$/p" "$1" | grep -q "zmc_every(0, NULL);"' _ "$ZB"
check "0503 : l'état voulu reste dans ~/.config/ztmetro/bluetooth (0126, la tuile du shell le lit)" bash -c \
	'grep -q "%s/.config/ztmetro/bluetooth" "$1" && sed -n "/case ACT_BT_POWER: {/,/return true;/p" "$1" | grep -q "bt_save(on);"' _ "$ZB"
check "0503 : les demandes d'appairage ont une réponse (code comparé, tapé, affiché, autorisation)" bash -c \
	'for t in ZBT_D_CONFIRMER ZBT_D_AFFICHER ZBT_D_SAISIR_CODE ZBT_D_SAISIR_PIN ZBT_D_AUTORISER; do grep -q "$t" "$1" || exit 1; done;
	 grep -q "zbt_repondre(bt.z, yes," "$1" && grep -q "zbt_annuler_appairage(bt.z);" "$1"' _ "$ZB"
check "0503 : aucune adresse écrite dans le journal (règle 3 : l'erreur seule)" bash -c \
	'! grep -n "fprintf(stderr" "$1" | grep -q "adresse"' _ "$ZB"
check "0503 : nouvelles actions et page après les précédentes (les numéros connus ne bougent pas)" bash -c \
	'sed -n "/^enum action {/,/^};/p" "$1" | tr -d "\n" | grep -q "ACT_DEV_LOG,.*ACT_BT_DETAIL,.*ACT_BT_ANSWER,.*ACT_BT_CODE_FIELD,.*ACT_BT_UNNAMED," &&
	 sed -n "/^enum page {/,/^};/p" "$1" | tr -d "\n" | grep -q "PAGE_DEV_JOURNAL,.*PAGE_BT_DEVICE,"' _ "$ZS"
for t in "Show devices without a name" "%d hidden" "Speaker" "Headphones" "Maker" "Services" "forget this device" \
		"could not pair with %.60s: %s" "paired with %.60s, but could not connect: %s" "Pairing with %.60s. Does it show %s?" \
		"Connected, battery %d%%, %s" "the device does not answer (off, or too far)" "This phone is not visible to other devices."; do
	check "0503 : « $t » en français et en allemand" bash -c \
		'grep -qF "{ \"$1\", \"" "$2/core/ztlang-fr.h" && grep -qF "{ \"$1\", \"" "$2/core/ztlang-de.h"' _ "$t" "$Z"
done
