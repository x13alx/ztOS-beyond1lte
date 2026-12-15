# shellcheck shell=bash
# Contrôles du correctif 0510 (shell 5, dans ztmetro.c avec l'accord du shell 4) :
# les six bordures du shell par core/ztedge.h, texte et glyphes blancs.
ZM=$Z/ztmetro.c
check "0510 : le shell inclut core/ztedge.h" grep -q '^#include "core/ztedge.h"' "$ZM"
check "0510 : anneau des boutons ronds en gris (zt_edge_ring), le glyphe repasse en blanc" bash -c \
	'sed -n "/^static void draw_rounds(/,/^}\$/p" "$1" | grep -A1 -F "zt_edge_ring(cr, c, c, c - 0.5, false);" | grep -qF "cairo_set_source_rgb(cr, 1, 1, 1);"' _ "$ZM"
check "0510 : écran d'échec du capteur : deux bordures grises, plus de rouge" bash -c \
	'b=$(sed -n "/^static void draw_sensorhub_fail(/,/^}\$/p" "$1");
	 [ "$(grep -c "zt_edge_rect(cr, pad, btn_y[12], content_w, btn_h, false);" <<< "$b")" = 2 ] &&
	 ! grep -B2 -F "zt_edge_rect(cr, pad, btn_y1" <<< "$b" | grep -qF "cairo_set_source_rgb(cr, 0.95, 0.2, 0.2);"' _ "$ZM"
# (l'icône d'alerte en haut de cet écran reste rouge : un glyphe, pas une bordure)
check "0510 : bulle des accents, « tout fermer », capture d'écran : bordures grises" bash -c \
	'sed -n "/^static void draw_accents(/,/^}\$/p" "$1" | grep -qF "zt_edge_rect(cr, 0, 0, w, h, false);" &&
	 sed -n "/^static void switcher_open(/,/^}\$/p" "$1" | grep -qF "zt_edge_rect(cr, 0, 0, CLOSE_ALL_W, CLOSE_ALL_H, false);" &&
	 sed -n "/^static void shot_button(/,/^}\$/p" "$1" | grep -qF "zt_edge_rect(cr, x, y, w, h, false);"' _ "$ZM"
check "0510 : les cinq boutons possibles du dialogue en gris, texte en blanc" bash -c \
	'b=$(sed -n "/^static void draw_dialog(struct zt_server \*server) {\$/,/^}\$/p" "$1");
	 [ "$(grep -c "zt_edge_rect(cr, pad" <<< "$b")" = 5 ] && ! grep -q "cairo_stroke(cr);" <<< "$b"' _ "$ZM"
