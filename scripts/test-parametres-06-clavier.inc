# Contrôles du correctif 0504 (champs de chiffres dits au clavier du shell), lus
# par test-parametres-06.sh et par ztmetro-controles.d/0504-*.sh ($Z, $ZS, check).
echo "== 0504 : champs de chiffres, pavé numérique"
check "0504 : PIN de la carte en chiffres" grep -qF \
	'zmc_textbox_kind(cr, y, "PIN code", shown, sim_pin_focus, ACT_SIM_PIN_FIELD, 0, ZMC_KIND_DIGITS);' "$ZS"
check "0504 : date et heure en chiffres" bash -c \
	'grep -qF "\"Date (YYYY-MM-DD)\", date_fields[0], date_focus == 0, ACT_DATE_FIELD, 0, ZMC_KIND_DIGITS);" "$1" &&
	 grep -qF "\"Time (HH:MM)\", date_fields[1], date_focus == 1, ACT_DATE_FIELD, 1, ZMC_KIND_DIGITS);" "$1"' _ "$ZS"
check "0504 : l'heure reçoit « : » d'un « . » ou d'une « , », et seul après deux chiffres" bash -c \
	'b=$(sed -n "/^static void typed(const char \*text) {\$/,/^}\$/p" "$1");
	 grep -qF "char c = text[0] == '"'"'.'"'"' || text[0] == '"'"','"'"' ? '"'"':'"'"' : text[0];" <<< "$b" &&
	 grep -qF "len == 2 && !strchr(field, '"'"':'"'"')" <<< "$b"' _ "$ZS"
check "0504 : code Bluetooth à six chiffres sur le pavé, PIN Bluetooth en lettres" grep -qF \
	'bt.ask == ZBT_D_SAISIR_CODE ? ZMC_KIND_DIGITS : ZMC_KIND_TEXT);' "$Z/settings/btpage.h"
check "0504 : les champs de texte restent du texte (mot de passe, Wi-Fi, APN, fuseau)" bash -c \
	'! grep -n "zmc_textbox_kind" "$1" | grep -q "Password\|Network name\|captions\[i\]\|Time zone\|NTP"' _ "$ZS"
