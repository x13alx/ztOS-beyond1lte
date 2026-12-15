// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/telephonie : les photos des contacts, pour les applis
 * (cairo et gdk-pixbuf ; zct, lui, n'en dépend pas). Une photo est un JPEG
 * carré de 1 024 px au plus dans <dossier de la base>/photos/, nommé dans la
 * colonne contact.photo. Les vignettes des listes sont décodées à la taille
 * voulue (le JPEG se décode réduit) et quelques-unes sont gardées.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef PHOTO_CONTACT_H
#define PHOTO_CONTACT_H

#include <stdbool.h>
#include <cairo.h>
#include "zct.h"

#define PHOTO_COTE_MAX 1024

/* La photo `nom` décodée à `px` pixels de côté, ou NULL. Gardée par la pièce
 * (24 au plus) : ne pas la détruire, ne pas la garder au-delà d'un dessin. */
cairo_surface_t *photo_contact(zct *t, const char *nom, int px);
/* Tout oublier (une photo a changé). */
void photo_contact_oublier(void);
/* Pose la photo d'une fiche depuis un fichier image (JPEG, PNG…) : recadrée
 * au carré par le milieu, réduite à 1 024 px, écrite en 0600 par un fichier
 * voisin et rename. L'ancienne photo de la fiche est retirée. ZCT_OK. */
int photo_contact_poser(zct *t, int64_t contact_id, const char *image);
/* Retire la photo d'une fiche (fichier et colonne). */
int photo_contact_retirer(zct *t, int64_t contact_id);

#endif
