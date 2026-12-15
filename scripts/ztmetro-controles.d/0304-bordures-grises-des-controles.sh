# shellcheck shell=bash
# Contrôles du correctif 0304 (shell 3) : bordures gris clair des contrôles du cœur.
check "0304 : core/ztedge.h présent" grep -q '^#define ZT_EDGE_REST	(0x8a / 255.0)' "$Z/core/ztedge.h"
check "0304 : le cœur inclut ztedge.h" grep -q '^#include "ztedge.h"' "$Z/core/zrnmetrocore.c"
check "0304 : cinq contrôles passent par zt_edge_rect ou zt_edge_ring" test "$(grep -c 'zt_edge_\(rect\|ring\)(cr' "$Z/core/zrnmetrocore.c")" = 5
absent "0304 : plus de zone de saisie blanche" 'cairo_set_source_rgb(cr, 0.78, 0.78, 0.78);' "$Z/core/zrnmetrocore.c"
