# Contrôles du correctif 2202 (shell 22) : « désinstaller » pour une appli
# Flatpak de l'utilisateur.
check "2202 : genre APP_REMOVE_FLATPAK" grep -q 'APP_REMOVE_PACKAGE,$' "$Z/ztmetro.c"
check "2202 : reconnu au dossier d'export de l'utilisateur seulement" \
	sh -c '[ "$(grep -c "flatpak/exports/share/applications/" "$1")" = 1 ] && grep -qF "\"/.local/share/flatpak/exports/share/applications/\"" "$1"' _ "$Z/ztmetro.c"
check "2202 : le décalage 49 est la longueur de ce dossier" \
	sh -c '[ "$(printf %s "/.local/share/flatpak/exports/share/applications/" | wc -c)" = 49 ] && [ "$(grep -c "flat + 49" "$1")" = 2 ]' _ "$Z/ztmetro.c"
check "2202 : avant le refus des systèmes en lecture seule (0091), qui reste" \
	sh -c 'awk "/return APP_REMOVE_FLATPAK;/{a=NR} /ztOS 0091: a package on a read-only system/{b=NR} END{exit !(a&&b&&a<b)}" "$1"' _ "$Z/ztmetro.c"
check "2202 : retrait par utilisateur, sans question, identifiant entre apostrophes" \
	grep -qF "\"exec flatpak uninstall --user --noninteractive -y -- '%s'\"" "$Z/ztmetro.c"
absent "2202 : jamais --delete-data ni --system depuis le shell" 'flatpak uninstall.*\(--delete-data\|--system\)' "$Z/ztmetro.c"
