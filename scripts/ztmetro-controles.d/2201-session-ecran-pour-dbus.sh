# Contrôles du correctif 2201 (shell 22) : la session donne son écran à D-Bus
# et à systemd utilisateur ; le dossier d'export Flatpak dans XDG_DATA_DIRS.
check "2201 : dbus-update-activation-environment --systemd, quatre variables" \
	sh -c 'tr -d "\n\t\"" < "$1" | grep -qF "exec dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_SESSION_TYPE XDG_CURRENT_DESKTOP XDG_DATA_DIRS"' _ "$Z/ztmetro.c"
check "2201 : après les setenv de l'écran, et pas en fenêtre (g_nested)" \
	sh -c 'awk "/setenv\\(\"WAYLAND_DISPLAY\"/{a=NR} /if \\(!g_nested\\) \\{/{if(a&&!b&&NR>a)b=NR} /dbus-update-activation-environment/{c=NR} END{exit !(a&&b&&c&&b>a&&c>b&&c-b<=2)}" "$1"' _ "$Z/ztmetro.c"
check "2201 : ztmetro-session, syntaxe sh" sh -n "$Z/ztmetro-session"
check "2201 : ztmetro-session exporte XDG_DATA_DIRS avant de lancer ztmetro" \
	sh -c 'awk "/^export XDG_DATA_DIRS\$/{a=NR} /^exec \\/usr\\/local\\/bin\\/ztmetro /{b=NR} END{exit !(a&&b&&a<b)}" "$1"' _ "$Z/ztmetro-session"
check "2201 : XDG_DATA_DIRS vide ou absent : export Flatpak, puis les dossiers ordinaires" \
	sh -c 'f=$(mktemp) && sed "/^exec \\/usr\\/local\\/bin\\/ztmetro/d; /^log=/,/^systemctl --user set-environment/d" "$1" > "$f" && printf "%s\n" "echo \"\$XDG_DATA_DIRS\"" >> "$f" && r=$(env -u XDG_DATA_DIRS -u XDG_DATA_HOME HOME=/h sh "$f"); rm -f "$f"; [ "$r" = /h/.local/share/flatpak/exports/share:/usr/local/share:/usr/share ]' _ "$Z/ztmetro-session"
check "2201 : déjà présent : pas ajouté deux fois" \
	sh -c 'f=$(mktemp) && sed "/^exec \\/usr\\/local\\/bin\\/ztmetro/d; /^log=/,/^systemctl --user set-environment/d" "$1" > "$f" && printf "%s\n" "echo \"\$XDG_DATA_DIRS\"" >> "$f" && r=$(env -u XDG_DATA_HOME HOME=/h XDG_DATA_DIRS=/a:/h/.local/share/flatpak/exports/share:/b sh "$f"); rm -f "$f"; [ "$r" = /a:/h/.local/share/flatpak/exports/share:/b ]' _ "$Z/ztmetro-session"
