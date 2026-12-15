# Contrôles du correctif 2200 (shell 22) : icônes des applis Flatpak de l'utilisateur.
check "2200 : icons_index parcourt le dossier d'export de l'utilisateur" \
	grep -qF '"%s/.local/share/flatpak/exports/share/icons"' "$Z/apps/ztapps.c"
check "2200 : celui du système est toujours parcouru" \
	grep -qF 'icons_walk("/var/lib/flatpak/exports/share/icons", "", 0);' "$Z/apps/ztapps.c"
check "2200 : les deux dossiers de .desktop de Flatpak sont toujours lus" \
	sh -c 'grep -qF ".local/share/flatpak/exports/share/applications" "$1" && grep -qF "/var/lib/flatpak/exports/share/applications" "$1"' _ "$Z/apps/ztapps.c"
