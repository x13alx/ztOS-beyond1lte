# Contrôles du correctif 1650-capteurs-iio-sensor-proxy.patch (shell 16,
# lot 3, 2026-12-14). Repris de la branche 06-capteurs (2026-12-12), où ils
# étaient dans test-ztmetro-patches.sh sous le numéro 0121.
#
# EN ATTENTE, comme le correctif : à poser dans scripts/ztmetro-controles.d/
# quand le correctif entre dans patches/ztmetro/ (voir
# docs/versions/06-s16-pret.md). Format : docs/versions/06-shells/fragments.md,
# section 4 ; lu par test-ztmetro-patches.sh après la série, avec check,
# absent, $Z.
#
# Ce correctif remplace la lecture IIO et la minuterie de 0042 : deux
# contrôles de 0042 dans test-ztmetro-patches.sh (« en marche seulement avec
# le fichier et le périphérique », « pas de minuterie sans la rotation ») ne
# tiennent plus après lui, et le contrôle de 0067 sur la ligne « ztmetro: »
# du Makefile voit core/ztlight.h en plus. Ces trois lignes sont au shell 1.
check "1650 : rotation seulement avec le fichier et l'accéléromètre du proxy" grep -qF '			bool on = server->rot_switch && b;' "$Z/ztmetro.c"
check "1650 : plus de minuterie ni de lecture IIO de la rotation" bash -c '! grep -qE "rot_tick|zt_rot_sample|zt_rot_feed" "$1"' _ "$Z/ztmetro.c"
check "1650 : capteurs demandés écran allumé seulement" grep -qF '	bool accel = server->screen_on && server->rot_switch;' "$Z/ztmetro.c"
check "1650 : appels asynchrones seulement (aucun sd_bus_call bloquant)" bash -c '! grep -qE "sd_bus_call\(|sd_bus_call_method\(|sd_bus_get_property" "$1"' _ "$Z/ztmetro.c"
check "1650 : la luminosité du proxy par le glissement de brightness-auto" grep -qF '		light_goal(server, g);' "$Z/ztmetro.c"
check "1650 : left-up = couché sur le côté droit" bash -c 'grep -A1 "\"left-up\"" "$1" | grep -qF "return ZT_ORIENT_RIGHT;"' _ "$Z/core/ztlight.h"
check "1650 : Paramètres dit light-auto à ztMETRO" grep -qF '"light-auto on\n" : "light-auto off\n"' "$Z/settings/ztsettings.c"
check "1650 : ztmetro lié à libsystemd" grep -qE '^PKGS = .* libsystemd$' "$Z/Makefile"
check "1650 : le Makefile suit core/ztlight.h avant core/ztosver.h" grep -qF "ztmetro: ztmetro.c core/ztrotate.h core/ztlight.h core/ztosver.h " "$Z/Makefile"
