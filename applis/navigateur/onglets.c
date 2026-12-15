// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : les onglets, en calcul pur. Qui est ouvert, qui
 * est devant, lesquels décharger pour garder la mémoire (étude, 3.9 : trois
 * vivants au départ, jamais le courant ni un qui joue ou télécharge). Ce
 * fichier ne touche ni au moteur ni à l'écran : navigateur.c le fait.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <string.h>

#include "nav.h"

void nav_onglets_init(struct nav_onglets *o)
{
	memset(o, 0, sizeof(*o));
	o->courant = -1;
	o->prochain_id = 1;
}

int nav_onglet_ouvrir(struct nav_onglets *o, bool prive, const char *adresse)
{
	if (o->n >= NAV_MAX_ONGLETS)
		return -1;
	struct nav_onglet *t = &o->t[o->n];
	memset(t, 0, sizeof(*t));
	t->id = o->prochain_id++;
	t->prive = prive;
	nav_nettoyer(t->adresse, sizeof(t->adresse), adresse ? adresse : "");
	o->n++;
	nav_onglet_montrer(o, o->n - 1);
	return o->n - 1;
}

void nav_onglet_montrer(struct nav_onglets *o, int rang)
{
	if (rang < 0 || rang >= o->n)
		return;
	o->courant = rang;
	o->t[rang].vu = ++o->horloge;
}

void nav_onglet_fermer(struct nav_onglets *o, int rang)
{
	if (rang < 0 || rang >= o->n)
		return;
	bool prive = o->t[rang].prive, etait_courant = rang == o->courant;
	memmove(&o->t[rang], &o->t[rang + 1], (size_t)(o->n - rang - 1) * sizeof(o->t[0]));
	o->n--;
	if (!etait_courant) {
		if (o->courant > rang)
			o->courant--;
		return;
	}
	/* le voisin de même sorte, à gauche d'abord, puis à droite ; sinon
	 * n'importe lequel ; sinon aucun */
	int choix = -1;
	for (int i = rang - 1; i >= 0 && choix < 0; i--)
		if (o->t[i].prive == prive)
			choix = i;
	for (int i = rang; i < o->n && choix < 0; i++)
		if (o->t[i].prive == prive)
			choix = i;
	if (choix < 0 && o->n > 0)
		choix = o->n - 1;
	o->courant = -1;
	nav_onglet_montrer(o, choix);
}

int nav_onglets_compte(const struct nav_onglets *o, bool prive)
{
	int k = 0;
	for (int i = 0; i < o->n; i++)
		k += o->t[i].prive == prive;
	return k;
}

int nav_onglet_de_sorte(const struct nav_onglets *o, bool prive, int k)
{
	for (int i = 0; i < o->n; i++)
		if (o->t[i].prive == prive && k-- == 0)
			return i;
	return -1;
}

int nav_onglet_par_id(const struct nav_onglets *o, int id)
{
	for (int i = 0; i < o->n; i++)
		if (o->t[i].id == id)
			return i;
	return -1;
}

int nav_onglets_a_decharger(const struct nav_onglets *o, int vivants, int *rangs, int max)
{
	int en_vie = 0, k = 0;
	bool garde[NAV_MAX_ONGLETS] = { false };
	for (int i = 0; i < o->n; i++) {
		if (!o->t[i].vue)
			continue;
		en_vie++;
		garde[i] = i == o->courant || o->t[i].son || o->t[i].telechargement;
	}
	while (en_vie > vivants && k < max) {
		int vieux = -1;
		for (int i = 0; i < o->n; i++) {
			if (!o->t[i].vue || garde[i])
				continue;
			bool deja = false;
			for (int j = 0; j < k; j++)
				deja |= rangs[j] == i;
			if (!deja && (vieux < 0 || o->t[i].vu < o->t[vieux].vu))
				vieux = i;
		}
		if (vieux < 0)
			break;	/* tous gardés : on dépasse, plutôt que couper du son */
		rangs[k++] = vieux;
		en_vie--;
	}
	return k;
}
