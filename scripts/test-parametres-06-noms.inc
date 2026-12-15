# Contrôles du correctif 0508 (noms Bluetooth sûrs), lus par
# test-parametres-06.sh et par ztmetro-controles.d/0508-*.sh ($Z, check).
echo "== 0508 : noms Bluetooth rendus sûrs"
ZB=$Z/settings/btpage.h
check "0508 : bt_safe garde l'UTF-8 entier, retire contrôles et changements de sens, coupe à 60 octets" bash -c \
	'b=$(sed -n "/^static void bt_safe(/,/^}\$/p" "$1");
	 grep -qF "(cp >= 0x202a && cp <= 0x202e) || (cp >= 0x2066 && cp <= 0x2069)" <<< "$b" &&
	 grep -qF "if (cp < 0x20 || cp == 0x7f" <<< "$b" && grep -qF "room = size < 61 ? size - 1 : 60;" <<< "$b"' _ "$ZB"
check "0508 : aucun alias dessiné ni copié brut (liste, titre, issues, demandes)" bash -c \
	'! grep -n "a->alias\|appareil->alias" "$1" | grep -v "bt_safe(\|strcmp(list\[i\]->alias" | grep -q .' _ "$ZB"
