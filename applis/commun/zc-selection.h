// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la sélection multiple, pour Fichiers (maquette B18,
 * troisième écran ; étude Fichiers 2.7) et Galerie (étude Galerie,
 * question 15). En-tête du shell 6 (lot 9, demande de x13alx du 2026-12-14).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Les éléments choisis sont gardés par clé (un identifiant de média, une
 * empreinte de chemin) : la sélection survit au changement de dossier, et
 * l'appli demande à chaque ligne si sa clé en est. Une liste ou une grille
 * peut se dessiner sur le fil du cœur qui dessine d'avance : les fonctions
 * qui CHANGENT la sélection prennent zmc_list_lock ; elles s'appellent donc
 * depuis .activate ou .hold, jamais depuis .render.
 *
 * Usage : appui long -> zc_selection_entrer + zc_selection_basculer ;
 * toucher en mode sélection -> zc_selection_basculer ; « retour » ou plus
 * rien de choisi -> zc_selection_quitter. Les cercles changent (B18 :
 * renommer, déplacer, dupliquer, supprimer, ...), le sous-titre dit
 * zc_selection_resume.
 */
#ifndef ZC_SELECTION_H
#define ZC_SELECTION_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <cairo.h>

struct zc_selection {
	bool active;		/* le mode sélection */
	uint64_t *cles;		/* triées ; à la pièce */
	int n, capacite;
};

void zc_selection_entrer(struct zc_selection *s);
/* Quitte le mode et vide. */
void zc_selection_quitter(struct zc_selection *s);
/* Vrai si la clé est maintenant choisie. */
bool zc_selection_basculer(struct zc_selection *s, uint64_t cle);
void zc_selection_choisir(struct zc_selection *s, uint64_t cle, bool choisie);
/* Tout choisir (ajoute ces clés) ; tout laisser (vide, reste en mode). */
void zc_selection_tout(struct zc_selection *s, const uint64_t *cles, int n);
void zc_selection_vider(struct zc_selection *s);
/* Garder seulement les clés encore présentes (après un balayage, une
 * suppression) ; rend combien sont parties. */
int zc_selection_garder(struct zc_selection *s, const uint64_t *presentes, int n);
bool zc_selection_contient(const struct zc_selection *s, uint64_t cle);
int zc_selection_nombre(const struct zc_selection *s);
/* Libère la mémoire (en quittant l'appli). */
void zc_selection_liberer(struct zc_selection *s);
/* L'empreinte d'un chemin, comme clé (FNV-1a 64). */
uint64_t zc_selection_cle_chemin(const char *chemin);

/* La case à cocher de B18 : carré bordé de gris, ou plein d'accent avec une
 * coche blanche. Son coin haut gauche en x, y. */
void zc_case(cairo_t *cr, double x, double y, double cote, bool cochee);
/* Par-dessus une vignette de côté `cote` (origine à son coin), en mode
 * sélection : une case en haut à droite ; choisie, un cadre d'accent et la
 * vignette légèrement assombrie. */
void zc_selection_tuile(cairo_t *cr, double cote, bool choisie);
/* « 2 éléments sélectionnés · 434 Ko » (« 1 élément sélectionné », sans
 * taille si octets < 0), par la langue. */
void zc_selection_resume(char *sortie, size_t n, int nombre, int64_t octets);

#endif
