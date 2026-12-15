// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : l'appui long sur précédent et suivant, en calcul pur
 * (pas d'écran, pas de minuterie : l'appelant les tient).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Étude Musique § 3.7 ; maquette B23 : « appui court : précédent / suivant ·
 * appui long : recul / avance rapide (×2, puis ×4 après 2 s) ».
 *
 * Le cœur ne donne qu'un « .hold » à 500 ms, sans la levée : l'appli suit donc
 * le doigt elle-même (.touch). Levée avant 500 ms : un précédent ou un
 * suivant ordinaire. À 500 ms : ×2 (ou recul ×2). À 2 s : ×4. Levée ou
 * annulation : ×1. Ce que veut dire ×2 en recul, c'est le démon qui le sait.
 */
#include "musique.h"

#define APPUI_LONG_MS 500
#define APPUI_PLUS_MS 2000

int m_appui_debut(struct m_appui *a, int sens, int64_t maintenant)
{
	a->sens = sens < 0 ? -1 : 1;
	a->debut = maintenant;
	a->vitesse = 1;
	return APPUI_LONG_MS;
}

int m_appui_temps(struct m_appui *a, int64_t maintenant, int *suite)
{
	int64_t t = maintenant - a->debut;
	int voulue = t >= APPUI_PLUS_MS ? 4 : t >= APPUI_LONG_MS ? 2 : 1;
	*suite = -1;
	if (!a->sens)
		return 0;
	if (voulue < 4)
		*suite = (int)((voulue == 1 ? APPUI_LONG_MS : APPUI_PLUS_MS) - t);
	voulue *= a->sens;
	if (voulue == 1 || voulue == -1 || voulue == a->vitesse)
		return 0;
	a->vitesse = voulue;
	return voulue;
}

int m_appui_fin(struct m_appui *a)
{
	int r = a->vitesse == 1 ? APPUI_COURT : APPUI_LACHE;
	if (!a->sens)
		r = APPUI_RIEN;
	a->sens = 0;
	a->vitesse = 1;
	return r;
}
