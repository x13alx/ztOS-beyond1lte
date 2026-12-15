# shellcheck shell=bash
# Contrôles du correctif 0511 (shell 5) : la ligne Bluetooth de l'accueil traduite et sûre.
ZB=$Z/settings/btpage.h
check "0511 : bt_summary passe le nom par bt_safe et un format que les tables ont" bash -c \
	'b=$(sed -n "/^static void bt_summary(/,/^}\$/p" "$1");
	 grep -qF "bt_safe(bt.e.nom_connecte, name, sizeof(name));" <<< "$b" && grep -qF "ZT_(\"connected to %.60s\"), name);" <<< "$b" &&
	 ! grep -vF "/*" <<< "$b" | grep -v "^\s*\*" | grep -qF "\"connected to %s\""' _ "$ZB"
check "0511 : « connected to %.60s » en français et en allemand" bash -c \
	'grep -qF "{ \"connected to %.60s\", \"" "$1/core/ztlang-fr.h" && grep -qF "{ \"connected to %.60s\", \"" "$1/core/ztlang-de.h"' _ "$Z"
