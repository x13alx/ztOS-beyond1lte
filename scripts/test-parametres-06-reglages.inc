# Contrôles du correctif 0507 (interrupteurs à témoin), lus par
# test-parametres-06.sh et par ztmetro-controles.d/0507-*.sh ($Z, $ZS, check).
echo "== 0507 : réglages des pièces nouvelles (témoins)"
ZW=$Z/settings/temoins.h
check "0507 : deux témoins seulement, ceux des propriétaires : donnees-ipv6.on (shell 15), son-appel.off (shell 14)" bash -c \
	'grep -qF "[WIT_IPV6] = { \"donnees-ipv6.on\", true," "$1" && grep -qF "[WIT_CALL] = { \"son-appel.off\", false," "$1" &&
	 [ "$(grep -o "ztos-temoin@[a-z0-9-]\+\.service" "$1" | sort -u | wc -l)" = 4 ]' _ "$ZW"
check "0507 : Paramètres n'écrit aucun témoin lui-même (systemctl start d'une unité permise par polkit)" bash -c \
	'! grep -q "fopen\|O_WRONLY\|O_CREAT\|unlink\|remove(" "$1" && grep -qF "char *argv[] = { \"systemctl\", \"start\"," "$1"' _ "$ZW"
check "0507 : un témoin de l'image (/etc/ztos) l'emporte, l'interrupteur ne fait rien" bash -c \
	'sed -n "/^static void wit_toggle(/,/^}\$/p" "$1" | grep -qF "|| wit_fixed(i)) return;"' _ "$ZW"
check "0507 : interrupteurs posés (mobile : IPv6 ; sonneries + sons : son des appels) ; charge rapide en lecture seule" bash -c \
	'sed -n "/^static double draw_mobile(cairo_t \*cr) {\$/,/^}\$/p" "$1" | grep -qF "wit_draw(cr, y, WIT_IPV6," &&
	 sed -n "/^static double draw_audio(cairo_t \*cr) {\$/,/^}\$/p" "$1" | grep -qF "wit_draw(cr, y, WIT_CALL," &&
	 sed -n "/^static double draw_battery(cairo_t \*cr) {\$/,/^}\$/p" "$1" | grep -qF "wit_draw_fast_charge(cr, y);" &&
	 ! grep -q "ACT_[A-Z_]*RAPIDE\|ACT_[A-Z_]*FAST" "$1" "$2"' _ "$ZS" "$ZW"
check "0507 : actions à la fin de l'énumération" bash -c \
	'sed -n "/^enum action {/,/^};/p" "$1" | tr -d "\n" | grep -q "ACT_BT_UNNAMED,.*ACT_WIT_IPV6,	*ACT_WIT_CALL,"' _ "$ZS"
check "0507 : pièces : le son des appels lu dans /run/zson-b1lte.appel (allumé par défaut)" \
	grep -qF '"/run/zson-b1lte.appel", "at this start", true },' "$Z/settings/piecespage.h"
for t in "IPv6 on mobile data" "Sound during calls" "Fast charging" "Set by the system image: it cannot be changed here." "At this start: on."; do
	check "0507 : « $t » en français et en allemand" bash -c \
		'grep -qF "{ \"$1\", \"" "$2/core/ztlang-fr.h" && grep -qF "{ \"$1\", \"" "$2/core/ztlang-de.h"' _ "$t" "$Z"
done
