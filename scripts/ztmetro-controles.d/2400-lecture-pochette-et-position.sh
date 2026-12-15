# shellcheck shell=bash
# Contrôles du correctif 2400 (shell 24) : ztnotifyd envoie la pochette, la durée et la position.
check "2400 : ligne « mediainfo » après « media »" grep -qF 'snprintf(info, sizeof(info), "mediainfo %s|%lld|%lld|%ld"' "$Z/notifyd/ztnotifyd.c"
check "2400 : Seeked fait regarder à nouveau" grep -qF "member='Seeked'" "$Z/notifyd/ztnotifyd.c"
# (depuis le recalage sur 0405 du shell 4 : les champs de « media » passent par media_out ; la pochette de « mediainfo » par plain)
check "2400 : champs de « media » assemblés par media_out (0405), jamais redécoupés" grep -qF 'media_out(out, sizeof(out), cur[0], cur[1], cur[2], cur[3]);' "$Z/notifyd/ztnotifyd.c"
check "2400 : la pochette de « mediainfo » rendue sûre (plain)" grep -qF 'plain(a, sizeof(a), art);' "$Z/notifyd/ztnotifyd.c"
absent "2400 : plus de redécoupage de la ligne assemblée" 'char \*fields\[4\] = { cur, NULL, NULL, NULL };' "$Z/notifyd/ztnotifyd.c"
