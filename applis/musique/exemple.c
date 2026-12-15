// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : une bibliothèque et une lecture inventées, pour les
 * rendus sans écran (ztmusique --render, tests). Noms fictifs, comme ceux des
 * maquettes (« Album un », « Artiste A »).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "musique.h"

static const char *const noms_pages[P_NOMBRE] = {
	"albums", "artistes", "morceaux", "listes", "album", "artiste", "liste", "lecteur", "file",
	"recherche", "reglages", "nouvelle-liste",
};

int m_page_par_nom(const char *nom)
{
	for (int i = 0; i < P_NOMBRE; i++)
		if (!strcmp(nom, noms_pages[i]))
			return i;
	return -1;
}

static const struct { const char *titre, *artiste; int annee; } albums[] = {
	{ "Album un", "Artiste A", 2019 }, { "Album deux", "Artiste B", 2021 },
	{ "Album trois", "Artiste C", 2008 }, { "Album quatre", "Artiste A", 2023 },
	{ "Chansons d'hiver", "Artiste D", 1997 }, { "Le Grand Large", "Artiste E", 2015 },
	{ "Nuits blanches", "Artiste B", 2011 }, { "Été 85", "Artiste F", 1985 },
};
#define N_ALBUMS ((int)(sizeof(albums) / sizeof(albums[0])))

static const char *const titres[] = {
	"Titre du morceau", "Morceau précédent", "Morceau suivant", "Encore un", "Et un autre",
	"À la claire fontaine", "Boulevard", "Café du port", "Derniers mots", "Été indien",
	"Fenêtre sur cour", "Grand soir", "Hôtel des postes", "Île déserte", "Jour de pluie",
	"Lumière", "Marée haute", "Nocturne", "Orage", "Petit matin",
};
#define N_TITRES ((int)(sizeof(titres) / sizeof(titres[0])))

static void morceau(struct m_morceau *m, int i)
{
	m->id = i + 1;
	m->titre = strdup(titres[i % N_TITRES]);
	m->artiste = strdup(albums[i % N_ALBUMS].artiste);
	m->album = strdup(albums[i % N_ALBUMS].titre);
	m->chemin = strdup("/exemple.flac");
	m->duree_ms = 150000 + (i * 37 % 120) * 1000;
	m->disque = 1;
	m->piste = i % 12 + 1;
}

static void album(struct m_album *a, int i)
{
	a->id = i + 1;
	a->titre = strdup(albums[i].titre);
	a->artiste = strdup(albums[i].artiste);
	a->pochette = strdup("");	/* pas de fichier : la couleur tirée du nom */
	a->annee = albums[i].annee;
	a->n = 10 + i;
	a->duree_ms = (int64_t)a->n * 205000;
}

static void lettres(struct m_rang **r, int *nr, const char *const *noms, int n)
{
	char avant[8] = "";
	*r = calloc((size_t)(2 * n + 1), sizeof(**r));
	*nr = 0;
	for (int i = 0; i < n; i++) {
		char cle[64], l[8];
		mu_cle_tri(cle, sizeof(cle), noms[i]);
		snprintf(l, sizeof(l), "%c", cle[0] >= 'a' && cle[0] <= 'z' ? cle[0] - 32 : '#');
		if (strcmp(l, avant)) {
			snprintf((*r)[*nr].lettre, sizeof((*r)[*nr].lettre), "%s", l);
			(*r)[(*nr)++].i = -1;
			snprintf(avant, sizeof(avant), "%s", l);
		}
		(*r)[(*nr)++].i = i;
	}
}

static int par_titre(const void *a, const void *b)
{
	char ca[64], cb[64];
	mu_cle_tri(ca, sizeof(ca), ((const struct m_morceau *)a)->titre);
	mu_cle_tri(cb, sizeof(cb), ((const struct m_morceau *)b)->titre);
	return strcmp(ca, cb);
}

void m_exemple(void)
{
	struct m_biblio *b = &m_biblio;
	m_biblio_liberer(b);
	b->n_albums = N_ALBUMS;
	b->albums = calloc(N_ALBUMS, sizeof(*b->albums));
	for (int i = 0; i < N_ALBUMS; i++)
		album(&b->albums[i], i);

	static const char *const artistes[] = { "Artiste A", "Artiste B", "Artiste C", "Artiste D", "Artiste E", "Artiste F" };
	b->n_artistes = 6;
	b->artistes = calloc(6, sizeof(*b->artistes));
	for (int i = 0; i < 6; i++) {
		b->artistes[i] = (struct m_artiste){ i + 1, strdup(artistes[i]), i == 0 || i == 1 ? 2 : 1, 12 + i * 3 };
	}
	lettres(&b->rangs_artistes, &b->n_rangs_artistes, artistes, 6);

	b->n_morceaux = N_TITRES;
	b->morceaux = calloc(N_TITRES, sizeof(*b->morceaux));
	for (int i = 0; i < N_TITRES; i++) {
		morceau(&b->morceaux[i], i);
		b->duree_ms += b->morceaux[i].duree_ms;
	}
	qsort(b->morceaux, N_TITRES, sizeof(*b->morceaux), par_titre);
	const char *noms[N_TITRES];
	for (int i = 0; i < N_TITRES; i++)
		noms[i] = b->morceaux[i].titre;
	lettres(&b->rangs_morceaux, &b->n_rangs_morceaux, noms, N_TITRES);

	static const struct { const char *nom, *origine; int n; int64_t id; } listes[] = {
		{ "favourites", "favoris", 12, 0 }, { "recently added", "recents", 100, 0 },
		{ "most played", "ecoutes", 37, 0 }, { "Route", "liste:1", 24, 1 }, { "Soirée", "liste:2", 9, 2 },
	};
	b->n_listes = 5;
	b->listes = calloc(5, sizeof(*b->listes));
	for (int i = 0; i < 5; i++) {
		b->listes[i].id = listes[i].id;
		b->listes[i].nom = strdup(listes[i].nom);
		b->listes[i].n = listes[i].n;
		snprintf(b->listes[i].origine, sizeof(b->listes[i].origine), "%s", listes[i].origine);
	}
	m_revision++;

	/* la lecture en cours : comme la maquette (« Titre du morceau », 1:24 sur 3:41) */
	m_lec = (struct m_lecture){ .joint = true, .etat = E_LECTURE, .rang = 1, .n = 12, .morceau = 1,
				    .pos = 84000, .a = zmc_now_ms(), .duree = 221000, .vitesse = 1, .volume = 100 };
	snprintf(m_lec.titre, sizeof(m_lec.titre), "Titre du morceau");
	snprintf(m_lec.artiste, sizeof(m_lec.artiste), "Artiste A");
	snprintf(m_lec.album, sizeof(m_lec.album), "Album un");
	m_lec.pos = 84000;
	m_lec.etat = E_PAUSE;	/* figé : le rendu ne dépend pas de l'heure */

	/* ce que montrent les pages poussées */
	m_detail_vider();
	int page = zmc.page;
	if (page == P_ALBUM || page == P_LISTE || page == P_FILE || page == P_ARTISTE || page == P_RECHERCHE) {
		int n = page == P_ALBUM ? 10 : page == P_FILE ? 12 : page == P_RECHERCHE ? 2 : 8;
		m_detail.morceaux = calloc((size_t)n, sizeof(*m_detail.morceaux));
		for (int i = 0; i < n; i++) {
			morceau(&m_detail.morceaux[i], page == P_ALBUM ? i * N_ALBUMS : i);
			m_detail.morceaux[i].piste = i + 1;
			m_detail.duree_ms += m_detail.morceaux[i].duree_ms;
		}
		m_detail.n = n;
	}
	if (page == P_ALBUM) {
		snprintf(m_detail.titre, sizeof(m_detail.titre), "Album un");
		snprintf(m_detail.sous_titre, sizeof(m_detail.sous_titre), "Artiste A · 2019");
		snprintf(m_detail.origine, sizeof(m_detail.origine), "album:1");
	} else if (page == P_ARTISTE) {
		snprintf(m_detail.titre, sizeof(m_detail.titre), "Artiste A");
		m_detail.albums = calloc(2, sizeof(*m_detail.albums));
		album(&m_detail.albums[0], 0);
		album(&m_detail.albums[1], 3);
		m_detail.n_albums = 2;
	} else if (page == P_LISTE) {
		snprintf(m_detail.titre, sizeof(m_detail.titre), "Route");
		m_detail.id = 1;
	} else if (page == P_FILE) {
		snprintf(m_detail.sous_titre, sizeof(m_detail.sous_titre), "tout");
	} else if (page == P_RECHERCHE) {
		snprintf(m_saisie, sizeof(m_saisie), "été");
		m_detail.artistes = calloc(1, sizeof(*m_detail.artistes));
		m_detail.artistes[0] = (struct m_artiste){ 6, strdup("Artiste F"), 1, 11 };
		m_detail.n_artistes = 1;
		m_detail.albums = calloc(1, sizeof(*m_detail.albums));
		album(&m_detail.albums[0], 7);
		m_detail.n_albums = 1;
	}
}
