// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : ancien en-tête du shell 6 pour le cache de vignettes
 * par clé. Repris par le shell 3 dans zc-vignettes.h (version 1.1) : ce
 * fichier n'est plus qu'un renvoi (et la déclaration du décodeur, plus bas),
 * gardé pour ce qui l'inclut encore
 * (Galerie). Inclure zc-vignettes.h à la place ; il sera retiré quand plus
 * rien ne l'inclura.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "zc-vignettes.h"

#ifndef ZC_VIGNETTES_DECODEUR
#define ZC_VIGNETTES_DECODEUR
/* Ajout de la veille du shell 6 (demande du shell 25), en attendant sa place
 * dans zc-vignettes.h (demandé au shell 3) : un décodeur facultatif pour les
 * clés. Il tourne sur le fil de travail, AVANT gdk-pixbuf : il rend une
 * image (une vidéo : une image qu'il en tire) de taille quelconque, dont la
 * pièce prend le carré du milieu, réduit à `cote`, et qu'elle garde sur
 * disque comme les autres ; ou NULL, et gdk-pixbuf est essayé sur le chemin.
 * La surface rendue est détruite par la pièce. */
#include <stdint.h>
#include <cairo.h>
void zc_vignettes_decodeur(cairo_surface_t *(*decodeur)(uint64_t cle, int cote));
#endif
