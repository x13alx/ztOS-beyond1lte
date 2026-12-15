// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : l'en-tête unique des pièces communes des applis.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Interfaces FIGÉES le 2026-12-14 (version 1). Une signature publiée ne
 * change plus ; ce qui manque s'ajoute (nouvelle fonction, nouvel en-tête).
 * Règles du dossier : ../LISEZ-MOI.md.
 *
 * Conventions de toutes les pièces :
 *  - préfixe zc_, noms en français sans accents ;
 *  - longueurs en points du cœur (zmc.width), couleurs en 0xRRGGBB ;
 *  - textes en UTF-8 ; un texte « affiché » est une clé anglaise de ztlang,
 *    un texte « brut » (nom, numéro, chemin) n'est jamais traduit ;
 *  - une fonction qui dessine prend le cairo_t de .render et ne garde rien ;
 *  - aucune pièce n'arme de minuterie ni ne redessine au repos.
 */
#ifndef ZC_H
#define ZC_H

#include "zrnmetrocore.h"

#define ZC_VERSION 1

/* À appeler une fois, avant zmc_run : retient le nom de l'appli (celui de son
 * dossier de données, ~/.local/share/ztos/<appli>/), pose umask 077, ajoute
 * les tables de langue de commun/. Faux si `appli` est vide ou contient « / ». */
bool zc_init(const char *appli);
const char *zc_appli(void);	/* le nom donné à zc_init, ou "" */

#include "zc-util.h"
#include "zc-couleur.h"
#include "zc-monogramme.h"
#include "zc-cercles.h"
#include "zc-onglets.h"
#include "zc-pin.h"
#include "zc-types.h"
#include "zc-voile.h"
#include "zc-grille.h"
#include "zc-vignettes.h"
#include "zc-forme.h"
#include "zc-base.h"
#include "zc-travail.h"
#include "zc-corbeille.h"
#include "zc-ouvrir.h"
#include "zc-roues.h"	/* (1.1 : sélecteur à roues, shell 6) */
#include "zc-selection.h"	/* (1.2 : sélection multiple, shell 6) */
#include "zc-corbeille-vue.h"	/* (1.2 : page de la corbeille, shell 6) */
#include "zc-theme.h"	/* (1.3 : thème clair ou sombre, shell 6) */

#endif
