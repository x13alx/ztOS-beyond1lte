# Contrôles du correctif 0506 (page « pièces de la 0.6 »), lus par
# test-parametres-06.sh et par ztmetro-controles.d/0506-*.sh ($Z, $ZS, check).
echo "== 0506 : pièces de la 0.6"
ZP=$Z/settings/piecespage.h
check "0506 : page nommée dev-pieces, ouverte depuis les options pour les développeurs" bash -c \
	'grep -qF "{ \"dev-pieces\", PAGE_DEV_PIECES }" "$1" && grep -qF "ACT_OPEN_PAGE, PAGE_DEV_PIECES);" "$1" &&
	 grep -qF "case PAGE_DEV_PIECES: return draw_dev_pieces(cr);" "$1"' _ "$ZS"
check "0506 : les onze pièces de la consigne (socle, sondes, chargeur, prise, son des appels, casque, IPv6, capteurs, proximité, caméras)" bash -c \
	'for t in "\"socle\"" "zsondes_b1lte" "\"chgnoyau\"" "max77705_prise_b1lte" "\"son-appel\"" "54-zrn-bluetooth-appel.conf" \
		"\"donnees-ipv6\"" "\"hub\"" "1-0048/ear_detect" "/dev/video0" "\"topsys\""; do grep -qF -- "$t" "$1" || exit 1; done' _ "$ZP"
check "0506 : lecture seule (aucune écriture, aucun lancement)" bash -c \
	'! grep -q "fopen([^)]*\"[wa]\|O_WRONLY\|O_RDWR\|system(\|popen(\|fork(\|exec[lv]" "$1"' _ "$ZP"
check "0506 : « .off » l'emporte, puis « .on », puis la simulation ; /var/lib/ztos avant /etc/ztos" bash -c \
	'grep -qF "{ \"off\", \"off\" }, { \"on\", \"on\" }, { \"sim\", \"simulation\" }, { \"simulation\", \"simulation\" }," "$1" &&
	 grep -qF "ZT_HW_ROOT \"/var/lib/ztos\", ZT_HW_ROOT \"/etc/ztos\"" "$1"' _ "$ZP"
check "0506 : tout chemin passe par ZT_HW_ROOT (la table des preuves le reçoit à la lecture)" bash -c \
	'grep -qF "snprintf(path, sizeof(path), \"%s%s\", ZT_HW_ROOT, p->proof);" "$1" &&
	 ! sed "/^static const struct piece PIECES\[\] = {/,/^};/d" "$1" | grep -n "\"/\(sys\|proc\|run\|dev\|var\|etc\)/" |
		grep -v "ZT_HW_ROOT \"/\|\"/var/lib/ztos\" : \"/etc/ztos\"" | grep -q .' _ "$ZP"
check "0506 : relue toutes les 2 s, minuteur arrêté hors de la page" bash -c \
	'grep -qF "if (page == PAGE_DEV_PIECES) zmc_every(2000, pieces_tick);" "$1" &&
	 sed -n "/^static void pieces_tick(/,/^}\$/p" "$2" | grep -q "zmc_every(0, NULL);"' _ "$ZS" "$ZP"
for t in "pieces of 0.6" "turned off" "simulation" "loaded, not turned on" "witness: %s" "%smodules: %d of %d loaded" "Charger (shell 13)"; do
	check "0506 : « $t » en français et en allemand" bash -c \
		'grep -qF "{ \"$1\", \"" "$2/core/ztlang-fr.h" && grep -qF "{ \"$1\", \"" "$2/core/ztlang-de.h"' _ "$t" "$Z"
done
check "0506 : un module en « dry » donne « simulation », quoi que dise le reste ; une preuve à valeur ne compte que si elle dit oui" bash -c \
	'grep -qF "!strcmp(mode, \"dry\") ? \"simulation\" :" "$1" &&
	 grep -qF "bool proof_yes = p->proof_value ? value[0] == '"'"'1'"'"' || value[0] == '"'"'Y'"'"'" "$1"' _ "$ZP"
