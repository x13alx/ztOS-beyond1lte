// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : faux moteur de lecture, pour les bancs.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Même interface que moteur-mpv.c, sans son ni décodage : un « morceau » dure
 * ZMUSIQUE_FAUX_DUREE_MS (400 ms par défaut) et s'écoule à l'horloge. Un fichier
 * absent, ou dont le nom contient « casse », échoue comme un fichier illisible.
 * Les événements sortent dans le même ordre que ceux de libmpv : début, prêt,
 * fin ; avec un morceau préparé, fin de l'ancien puis début du nouveau.
 */
#include "demon.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/timerfd.h>
#include <unistd.h>

#define FILE_EV 32

static int minuterie = -1;
static bool ouvert;
static uint64_t compteur;
static struct mo_evenement attente[FILE_EV];
static int n_attente;

static struct {
	uint64_t jeton;
	int64_t t0, pos0;	/* la position valait pos0 à l'instant t0 */
	bool pause, boucle;
	double vitesse;
} cur;
static uint64_t suivant;
static int64_t duree = 400;

static void pousser(enum mo_type type, uint64_t jeton, enum mo_fin fin, bool pause, const char *texte)
{
	if (n_attente >= FILE_EV)
		return;
	struct mo_evenement *e = &attente[n_attente++];
	memset(e, 0, sizeof(*e));
	e->type = type;
	e->jeton = jeton;
	e->fin = fin;
	e->pause = pause;
	if (texte)
		snprintf(e->texte, sizeof(e->texte), "%s", texte);
}

static int64_t position(void)
{
	if (!cur.jeton)
		return -1;
	if (cur.pause)
		return cur.pos0;
	return cur.pos0 + (int64_t)((double)(mu_mono_ms() - cur.t0) * cur.vitesse);
}

/* Arme la minuterie : tout de suite s'il y a des événements, sinon à la fin du morceau. */
static void armer(void)
{
	struct itimerspec t = { 0 };
	if (n_attente) {
		t.it_value.tv_nsec = 1;
	} else if (cur.jeton && !cur.pause) {
		int64_t reste = (int64_t)((double)(duree - position()) / cur.vitesse);
		if (reste < 1)
			reste = 1;
		t.it_value.tv_sec = reste / 1000;
		t.it_value.tv_nsec = (reste % 1000) * 1000000;
	}
	timerfd_settime(minuterie, 0, &t, NULL);
}

/* Fait passer le temps : fins de morceaux, enchaînement sur le morceau préparé. */
static void ecouler(void)
{
	while (cur.jeton && !cur.pause && position() >= duree) {
		if (cur.boucle) {
			cur.pos0 = 0;
			cur.t0 = mu_mono_ms();
			continue;
		}
		pousser(MO_FIN, cur.jeton, MO_FIN_NATURELLE, false, NULL);
		cur.jeton = 0;
		if (suivant) {
			cur.jeton = suivant;
			cur.pos0 = 0;
			cur.t0 = mu_mono_ms();
			suivant = 0;
			pousser(MO_DEBUT, cur.jeton, 0, false, NULL);
			pousser(MO_PRET, 0, 0, false, NULL);
		}
	}
}

static int fm_init(void)
{
	const char *d = getenv("ZMUSIQUE_FAUX_DUREE_MS");
	if (d && atoi(d) > 0)
		duree = atoi(d);
	minuterie = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC | TFD_NONBLOCK);
	return minuterie;
}

static int fm_ouvrir(const char *gain, double volume)
{
	(void)gain; (void)volume;
	ouvert = true;
	return 0;
}

static bool fm_ouvert(void)
{
	return ouvert;
}

static void fm_fermer(void)
{
	ouvert = false;
	memset(&cur, 0, sizeof(cur));
	suivant = 0;
	n_attente = 0;
	armer();
}

static bool lisible(const char *chemin)
{
	return !access(chemin, R_OK) && !strstr(chemin, "casse");
}

static uint64_t fm_charger(const char *chemin, int64_t debut_ms)
{
	if (!ouvert)
		return 0;
	ecouler();
	if (cur.jeton)
		pousser(MO_FIN, cur.jeton, MO_FIN_AUTRE, false, NULL);
	suivant = 0;
	uint64_t j = ++compteur;
	pousser(MO_DEBUT, j, 0, false, NULL);
	if (!lisible(chemin)) {
		cur.jeton = 0;
		pousser(MO_FIN, j, MO_FIN_ERREUR, false, "fichier illisible");
	} else {
		cur.jeton = j;
		cur.pos0 = debut_ms;
		cur.t0 = mu_mono_ms();
		cur.pause = false;
		cur.vitesse = 1;
		pousser(MO_PRET, 0, 0, false, NULL);
	}
	armer();
	return j;
}

static uint64_t fm_preparer(const char *chemin)
{
	if (!ouvert || !cur.jeton || !lisible(chemin))
		return 0;
	suivant = ++compteur;
	return suivant;
}

static void fm_oublier(void)
{
	suivant = 0;
}

static void fm_passer(void)
{
	if (!cur.jeton || !suivant)
		return;
	pousser(MO_FIN, cur.jeton, MO_FIN_AUTRE, false, NULL);
	cur.jeton = suivant;
	cur.pos0 = 0;
	cur.t0 = mu_mono_ms();
	suivant = 0;
	pousser(MO_DEBUT, cur.jeton, 0, false, NULL);
	pousser(MO_PRET, 0, 0, false, NULL);
	armer();
}

static void fm_pause(bool pause)
{
	if (!cur.jeton || cur.pause == pause)
		return;
	cur.pos0 = position();
	cur.t0 = mu_mono_ms();
	cur.pause = pause;
	pousser(MO_PAUSE, 0, 0, pause, NULL);
	armer();
}

static void fm_aller(int64_t ms, bool relatif)
{
	if (!cur.jeton)
		return;
	int64_t p = relatif ? position() + ms : ms;
	cur.pos0 = p < 0 ? 0 : p;
	cur.t0 = mu_mono_ms();
	pousser(MO_PRET, 0, 0, false, NULL);
	armer();
}

static void fm_vitesse(double v)
{
	if (!cur.jeton || v <= 0)
		return;
	cur.pos0 = position();
	cur.t0 = mu_mono_ms();
	cur.vitesse = v;
	armer();
}

static void fm_muet(bool muet)
{
	(void)muet;
}

static void fm_volume(double v)
{
	(void)v;
}

static void fm_boucle(bool un_seul)
{
	cur.boucle = un_seul;
}

static int64_t fm_position(void)
{
	int64_t p = position();
	return p > duree ? duree : p;
}

static int64_t fm_duree(void)
{
	return cur.jeton ? duree : 0;
}

static bool fm_evenement(struct mo_evenement *e)
{
	uint64_t tours;
	if (read(minuterie, &tours, sizeof(tours)) < 0) { /* rien à vider */ }
	ecouler();
	if (!n_attente) {
		armer();
		return false;
	}
	*e = attente[0];
	memmove(attente, attente + 1, (size_t)(--n_attente) * sizeof(attente[0]));
	armer();
	return true;
}

const struct moteur moteur_faux = {
	.init = fm_init,
	.ouvrir = fm_ouvrir,
	.ouvert = fm_ouvert,
	.fermer = fm_fermer,
	.charger = fm_charger,
	.preparer = fm_preparer,
	.oublier = fm_oublier,
	.passer = fm_passer,
	.pause = fm_pause,
	.aller = fm_aller,
	.vitesse = fm_vitesse,
	.muet = fm_muet,
	.volume = fm_volume,
	.boucle = fm_boucle,
	.position = fm_position,
	.duree = fm_duree,
	.evenement = fm_evenement,
};
