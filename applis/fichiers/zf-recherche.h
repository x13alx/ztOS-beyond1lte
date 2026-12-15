// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/fichiers : la recherche par nom, à la demande, sans indexeur.
 * Un parcours du dossier personnel sur un fil à elle : résultats au fil de
 * l'eau, annulable, plafonnée. Aucune dépendance au cœur ni à cairo.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * « Le nom contient », sans casse ni accents ; plusieurs mots : tous doivent
 * y être. Écartés : les dossiers cachés (sauf réglage), la corbeille, les
 * autres systèmes de fichiers, les liens vers des dossiers (pas de boucle).
 * Les dossiers proches de la racine sont parcourus d'abord : ce qui est près
 * arrive en premier.
 */
#ifndef ZF_RECHERCHE_H
#define ZF_RECHERCHE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define ZF_RECHERCHE_PLAFOND 500	/* au-delà : « affinez la recherche » */

struct zf_trouve {
	char *chemin;		/* absolu */
	bool dossier;
	int64_t taille;
	int64_t modifie;	/* secondes Unix */
};

struct zf_resultats {
	struct zf_trouve *t;	/* dans l'ordre d'arrivée */
	int n, cap;
	bool en_cours;		/* le parcours tourne encore */
	bool plafond;		/* arrêté au plafond */
	uint64_t revision;	/* change quand la liste change */
};

struct zf_recherche;
struct zf_recherche *zf_recherche_cree(void);
void zf_recherche_detruit(struct zf_recherche *r);
/* Lisible quand des résultats sont arrivés ou que le parcours est fini : à
 * donner à zmc_watch_fd. Muet au repos. */
int zf_recherche_fd(const struct zf_recherche *r);
/* Annule le parcours en cours, vide `res` et en lance un autre depuis
 * `racine`. Des mots vides (ou faits d'espaces) : rien n'est lancé.
 * L'attente de 300 ms après la dernière frappe est l'affaire de l'appelant. */
void zf_recherche_lance(struct zf_recherche *r, struct zf_resultats *res, const char *racine,
		const char *mots, bool avec_caches);
/* Annule le parcours en cours ; `res` garde ce qui est déjà arrivé. */
void zf_recherche_arrete(struct zf_recherche *r, struct zf_resultats *res);
/* Depuis le fil d'interface : range dans `res` ce qui est arrivé. Vrai si
 * `res` a changé. */
bool zf_recherche_recolte(struct zf_recherche *r, struct zf_resultats *res);
void zf_resultats_libere(struct zf_resultats *res);

#endif
