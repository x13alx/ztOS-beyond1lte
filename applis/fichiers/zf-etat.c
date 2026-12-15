// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : l'état de l'interface, sans dessin. Voir zf-etat.h.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zf-etat.h"
#include "zc-corbeille.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void copie(char *sortie, const char *texte) {
	snprintf(sortie, ZF_CHEMIN_MAX, "%s", texte);
}

static void histoire_vide(struct zf_onglet_dossier *o) {
	for (int i = 0; i < o->n_histoire; i++) free(o->histoire[i]);
	o->n_histoire = 0;
}

void zf_etat_init(struct zf_vue *e, const char *depart) {
	memset(e, 0, sizeof(*e));
	e->page = ZF_EXPLORER;
	copie(e->explorer.chemin, depart && depart[0] == '/' ? depart : zf_maison());
	copie(e->systeme.chemin, "/");
}

void zf_etat_libere(struct zf_vue *e) {
	zf_selection_sort(e);
	free(e->coches);
	histoire_vide(&e->explorer);
	histoire_vide(&e->systeme);
	memset(e, 0, sizeof(*e));
}

/* ---- onglets ---- */

int zf_pages_ouvertes(const struct zf_vue *e) {
	return e->racine ? 5 : 4;
}

int zf_onglets_vus(const struct zf_vue *e, enum zf_page vus[ZF_ONGLETS_VUS]) {
	int n = zf_pages_ouvertes(e);
	/* la fenêtre contient la page active ; avec cinq pages, elle commence à
	 * « récents » dès que la racine est active, sinon à « favoris » */
	int debut = n > ZF_ONGLETS_VUS && e->page == ZF_RACINE ? n - ZF_ONGLETS_VUS : 0;
	int k = 0;
	for (int p = debut; p < n && k < ZF_ONGLETS_VUS; p++) vus[k++] = (enum zf_page)p;
	return k;
}

int zf_page_voisine(const struct zf_vue *e, int sens) {
	int p = (int)e->page + (sens < 0 ? -1 : 1);
	return p >= 0 && p < zf_pages_ouvertes(e) ? p : -1;
}

bool zf_va_page(struct zf_vue *e, enum zf_page p) {
	if ((int)p < 0 || (int)p >= zf_pages_ouvertes(e)) return false;
	e->page = p;
	return true;
}

/* ---- dossiers ---- */

struct zf_onglet_dossier *zf_onglet(struct zf_vue *e) {
	return e->page == ZF_EXPLORER ? &e->explorer : e->page == ZF_RACINE ? &e->systeme : NULL;
}

const char *zf_dossier_affiche(const struct zf_vue *e) {
	return e->page == ZF_EXPLORER ? e->explorer.chemin : e->page == ZF_RACINE ? e->systeme.chemin : NULL;
}

static void pousse_histoire(struct zf_onglet_dossier *o) {
	if (o->n_histoire == ZF_HISTOIRE) {	/* la plus ancienne part */
		free(o->histoire[0]);
		memmove(o->histoire, o->histoire + 1, (ZF_HISTOIRE - 1) * sizeof(*o->histoire));
		o->n_histoire--;
	}
	char *c = strdup(o->chemin);
	if (c) o->histoire[o->n_histoire++] = c;
}

void zf_ouvre_dossier(struct zf_vue *e, const char *chemin) {
	if (!chemin || chemin[0] != '/') return;
	struct zf_onglet_dossier *o = zf_onglet(e);
	if (!o) {
		e->page = ZF_EXPLORER;
		o = &e->explorer;
	}
	if (!strcmp(o->chemin, chemin)) return;
	pousse_histoire(o);
	copie(o->chemin, chemin);
}

bool zf_monte(struct zf_vue *e) {
	struct zf_onglet_dossier *o = zf_onglet(e);
	char parent[ZF_CHEMIN_MAX];
	if (!o || !strcmp(o->chemin, "/") || !zf_parent(parent, sizeof(parent), o->chemin)) return false;
	pousse_histoire(o);
	copie(o->chemin, parent);
	return true;
}

/* chemin sous ancien → nouveau + reste ; vrai si changé */
static bool suit(char *chemin, size_t taille, const char *ancien, const char *nouveau) {
	if (!zf_est_sous(chemin, ancien)) return false;
	char suivi[ZF_CHEMIN_MAX];
	int n = snprintf(suivi, sizeof(suivi), "%s%s", nouveau, chemin + strlen(ancien));
	if (n <= 0 || (size_t)n >= sizeof(suivi) || (size_t)n >= taille) return false;
	memcpy(chemin, suivi, (size_t)n + 1);
	return true;
}

static void suit_alloue(char **chemin, const char *ancien, const char *nouveau) {
	char tampon[ZF_CHEMIN_MAX];
	copie(tampon, *chemin);
	if (!suit(tampon, sizeof(tampon), ancien, nouveau)) return;
	char *c = strdup(tampon);
	if (!c) return;
	free(*chemin);
	*chemin = c;
}

void zf_etat_deplace(struct zf_vue *e, const char *ancien, const char *nouveau) {
	struct zf_onglet_dossier *o[2] = { &e->explorer, &e->systeme };
	for (int k = 0; k < 2; k++) {
		suit(o[k]->chemin, ZF_CHEMIN_MAX, ancien, nouveau);
		for (int i = 0; i < o[k]->n_histoire; i++) suit_alloue(&o[k]->histoire[i], ancien, nouveau);
	}
	for (int i = 0; i < e->n_coches; i++) suit_alloue(&e->coches[i].chemin, ancien, nouveau);
}

bool zf_retour(struct zf_vue *e) {
	if (e->invite) {
		e->invite = false;
		return true;
	}
	if (e->selection) {
		zf_selection_sort(e);
		return true;
	}
	struct zf_onglet_dossier *o = zf_onglet(e);
	if (o && o->n_histoire) {
		char *c = o->histoire[--o->n_histoire];
		copie(o->chemin, c);
		free(c);
		return true;
	}
	if (e->page != ZF_EXPLORER) {
		e->page = ZF_EXPLORER;
		return true;
	}
	return false;
}

/* ---- sélection ---- */

static int rang_coche(const struct zf_vue *e, const char *chemin) {
	for (int i = 0; i < e->n_coches; i++)
		if (!strcmp(e->coches[i].chemin, chemin)) return i;
	return -1;
}

bool zf_coche(const struct zf_vue *e, const char *chemin) {
	return rang_coche(e, chemin) >= 0;
}

void zf_coche_ajoute(struct zf_vue *e, const char *chemin, int64_t taille, bool dossier) {
	if (!chemin || chemin[0] != '/' || zf_coche(e, chemin)) return;
	if (e->n_coches == e->cap_coches) {
		int cap = e->cap_coches ? e->cap_coches * 2 : 16;
		struct zf_coche *plus = realloc(e->coches, (size_t)cap * sizeof(*plus));
		if (!plus) return;
		e->coches = plus;
		e->cap_coches = cap;
	}
	char *c = strdup(chemin);
	if (!c) return;
	e->coches[e->n_coches++] = (struct zf_coche){ c, dossier ? 0 : taille, dossier };
	e->selection = true;
}

void zf_coche_bascule(struct zf_vue *e, const char *chemin, int64_t taille, bool dossier) {
	int i = rang_coche(e, chemin);
	if (i < 0) {
		zf_coche_ajoute(e, chemin, taille, dossier);
		return;
	}
	free(e->coches[i].chemin);
	memmove(&e->coches[i], &e->coches[i + 1], (size_t)(e->n_coches - i - 1) * sizeof(*e->coches));
	if (--e->n_coches == 0) e->selection = false;	/* plus rien de coché : sortie */
}

void zf_selection_entre(struct zf_vue *e) {
	e->selection = true;
}

void zf_selection_sort(struct zf_vue *e) {
	for (int i = 0; i < e->n_coches; i++) free(e->coches[i].chemin);
	e->n_coches = 0;
	e->selection = false;
}

int64_t zf_coches_octets(const struct zf_vue *e) {
	int64_t total = 0;
	for (int i = 0; i < e->n_coches; i++) total += e->coches[i].taille;
	return total;
}

void zf_coches_verifie(struct zf_vue *e) {
	int garde = 0;
	for (int i = 0; i < e->n_coches; i++) {
		struct stat st;
		if (lstat(e->coches[i].chemin, &st) < 0) {
			free(e->coches[i].chemin);
			continue;
		}
		e->coches[garde++] = e->coches[i];
	}
	e->n_coches = garde;
	if (!garde) e->selection = false;
}

/* ---- droits ---- */

bool zf_inscriptible(const char *dossier) {
	if (!dossier || zf_pseudo_systeme(dossier)) return false;
	return faccessat(AT_FDCWD, dossier, W_OK | X_OK, AT_EACCESS) == 0;
}

bool zf_va_a_la_corbeille(const struct zf_vue *e, const char *chemin) {
	return e->page != ZF_RACINE && zc_corbeille_accepte(chemin);
}

/* ---- cercles et menu ---- */

/* Le dossier qui contient un coché peut-il être modifié ? (renommer,
 * déplacer, supprimer demandent d'écrire dans le dossier parent) */
static bool parents_inscriptibles(const struct zf_vue *e) {
	char parent[ZF_CHEMIN_MAX];
	for (int i = 0; i < e->n_coches; i++) {
		if (!zf_parent(parent, sizeof(parent), e->coches[i].chemin) || !zf_inscriptible(parent)) return false;
		if (zf_protege(e->coches[i].chemin)) return false;
	}
	return true;
}

static bool coches_hors_pseudo(const struct zf_vue *e) {
	for (int i = 0; i < e->n_coches; i++)
		if (zf_pseudo_systeme(e->coches[i].chemin)) return false;
	return true;
}

void zf_cercles(const struct zf_vue *e, struct zf_cercle_vu s[ZF_N_CERCLES]) {
	const char *d = zf_dossier_affiche(e);
	if (e->selection) {
		bool rien = e->n_coches == 0, modifiable = !rien && parents_inscriptibles(e);
		bool lisible = !rien && coches_hors_pseudo(e);
		/* dupliquer écrit à côté de l'original : même condition que renommer,
		 * mais rien n'est retiré ; on le laisse aux seuls dossiers inscriptibles */
		s[0] = (struct zf_cercle_vu){ ZF_C_RENOMMER, !modifiable || e->n_coches != 1 };
		s[1] = (struct zf_cercle_vu){ ZF_C_DEPLACER, !modifiable };
		s[2] = (struct zf_cercle_vu){ ZF_C_DUPLIQUER, !lisible || !modifiable };
		s[3] = (struct zf_cercle_vu){ ZF_C_SUPPRIMER, !modifiable };
		s[4] = (struct zf_cercle_vu){ ZF_C_PLUS, false };
		return;
	}
	s[0] = (struct zf_cercle_vu){ ZF_C_AFFICHAGE, false };
	/* rien à sélectionner dans /dev, /proc, /sys : aucune opération n'y est proposée */
	s[1] = (struct zf_cercle_vu){ ZF_C_SELECTION, e->page == ZF_FAVORIS || (d && zf_pseudo_systeme(d)) };
	s[2] = (struct zf_cercle_vu){ ZF_C_NOUVEAU_DOSSIER, !d || !zf_inscriptible(d) };
	s[3] = (struct zf_cercle_vu){ ZF_C_CHERCHER, e->page == ZF_RACINE };
	s[4] = (struct zf_cercle_vu){ ZF_C_PLUS, false };
}

int zf_menu(const struct zf_vue *e, enum zf_menu s[ZF_MENU_MAX]) {
	int n = 0;
	if (e->selection) {
		bool lisible = e->n_coches > 0 && coches_hors_pseudo(e);
		if (lisible) s[n++] = ZF_M_COPIER_VERS;
		if (lisible && e->n_coches == 1 && !e->coches[0].dossier) s[n++] = ZF_M_OUVRIR_AVEC;
		if (e->n_coches > 0 && e->page != ZF_RACINE) s[n++] = ZF_M_FAVORI;
		/* pas de « tout » dans l'onglet racine (§ 3.9) */
		if (e->page != ZF_RACINE && zf_dossier_affiche(e)) s[n++] = ZF_M_TOUT_SELECTIONNER;
		if (e->n_coches > 0) s[n++] = ZF_M_PROPRIETES;
		return n;
	}
	s[n++] = ZF_M_TRIER;
	s[n++] = ZF_M_CACHES;
	if (zf_dossier_affiche(e)) s[n++] = ZF_M_PROPRIETES_DOSSIER;
	if (e->page != ZF_RACINE) s[n++] = ZF_M_CORBEILLE;
	return n;
}

/* ---- geste de la racine ---- */

enum zf_geste zf_geste_tire(struct zf_vue *e, double x) {
	/* seulement au-delà de la dernière page, quand la racine n'existe pas encore */
	bool possible = e->page == ZF_RECHERCHE && !e->racine && !e->invite;
	bool pres = x >= 0 && x <= ZF_GESTE_BORD;
	if (possible && pres && !e->geste_arme) {
		e->geste_arme = true;
		return ZF_G_ARMER;
	}
	if ((!possible || !pres) && e->geste_arme) {
		e->geste_arme = false;
		return ZF_G_COUPER;
	}
	return ZF_G_RIEN;
}

enum zf_geste zf_geste_leve(struct zf_vue *e) {
	if (!e->geste_arme) return ZF_G_RIEN;
	e->geste_arme = false;
	return ZF_G_COUPER;
}

enum zf_geste zf_geste_echeance(struct zf_vue *e) {
	if (!e->geste_arme) return ZF_G_RIEN;	/* coupée entre-temps */
	e->geste_arme = false;
	if (e->page != ZF_RECHERCHE || e->racine) return ZF_G_RIEN;
	e->invite = true;
	return ZF_G_INVITE;
}

void zf_invite_repond(struct zf_vue *e, bool oui) {
	if (!e->invite) return;
	e->invite = false;
	if (!oui) return;
	e->racine = true;
	histoire_vide(&e->systeme);
	copie(e->systeme.chemin, "/");
	/* la sélection ne passe pas d'un monde à l'autre */
	zf_selection_sort(e);
	e->page = ZF_RACINE;
}
