# shellcheck shell=bash
# Contrôles du correctif 2401 (shell 24) : la carte de lecture du centre de notifications à la maquette v6.
check "2401 : « mediainfo » reçue par le shell" grep -qF 'strncmp(line, "mediainfo ", 10) == 0' "$Z/ztmetro.c"
check "2401 : la carte à la maquette" grep -q '^static void media_card_paint(struct zt_server \*server, cairo_t \*cr) {' "$Z/ztmetro.c"
check "2401 : minuterie de la barre seulement centre ouvert et en lecture" grep -q '^static void media_tick_sync(struct zt_server \*server) {' "$Z/ztmetro.c"
check "2401 : seule la rangée des boutons répond" grep -qF 'y >= shade_media_y(server) + SHADE_MEDIA_TOP && y < shade_media_y(server) + SHADE_MEDIA_H - 6' "$Z/ztmetro.c"
check "2401 : rendu d'essai ZTMETRO_MEDIAINFO" grep -qF 'getenv("ZTMETRO_MEDIAINFO")' "$Z/ztmetro.c"
