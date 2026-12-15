# Contrôles du correctif 0201 (shell 2, 0.6) : rendu des images de la vitrine.
# Lu par scripts/test-ztmetro-patches.sh après la série : $Z est l'arbre corrigé.
check "0201 : vitrine_render défini, et appelé seulement après render_to_files dans main" bash -c \
	'grep -q "^static void vitrine_render(struct zt_server \*server, const char \*dir) {" "$1" &&
	 grep -qF "int rendered = render_to_files(&server, argv[2]);" "$1" &&
	 grep -qF "vitrine_render(&server, argv[2]);	/* ztOS 0201 */" "$1" &&
	 [ "$(grep -c "vitrine_render(" "$1")" = 2 ]' _ "$Z/ztmetro.c"
check "0201 : ne joue qu'avec ZTMETRO_RENDER_NOTES (sans lui, la fonction rend tout de suite)" bash -c \
	'sed -n "/^static void vitrine_render/,/^}/p" "$1" | grep -qF "const char *file = getenv(\"ZTMETRO_RENDER_NOTES\");" &&
	 sed -n "/^static void vitrine_render/,/^}/p" "$1" | grep -q "if (!f) {"' _ "$Z/ztmetro.c"
check "0201 : les calques du verrouillage posés aux places du shell (LOCK_LIFT, LOCK_NOTE_Y), aucune position inventée" bash -c \
	'sed -n "/^static void vitrine_render/,/^}/p" "$1" | grep -qF "cairo_translate(cr, 0, -LOCK_LIFT * server->lock_lift);" &&
	 sed -n "/^static void vitrine_render/,/^}/p" "$1" | grep -qF "LOCK_NOTE_Y(server) * sc"' _ "$Z/ztmetro.c"
absent "0201 : aucune notification écrite en dur dans le correctif (elles viennent du fichier)" \
	'Léa\|Antoine\|Moreau\|Girard\|x13alx' "$PATCHES/0201-rendu-vitrine.patch"
