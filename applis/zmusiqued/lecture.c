// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : la machine de lecture du démon.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14. Étude : etude-06-musique.md § 3.1, 3.7, 3.8.
 *
 * Elle relie la file d'attente au moteur : lancer un morceau, préparer le
 * suivant pour l'enchaîner sans blanc, suivre les événements du moteur, tenir
 * l'état de reprise dans la base. Aucune minuterie au repos ; les seules
 * échéances sont :
 *   en lecture            l'état de reprise, toutes les 15 s
 *   pendant un recul      un saut toutes les 250 ms (appui long seulement)
 *   en pause              le moteur est rendu après 120 s, la position gardée
 *   au repos, sans client la sortie après 60 s
 */
#include "demon.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PAS_RECUL_MS 250

struct lecture lec = { .etat = ET_ARRET, .volume = 100, .vitesse = 1 };

static uint64_t jeton_courant, jeton_suivant;
static int pos_suivante = -1;	/* position (ordre de lecture) du morceau préparé */
static bool attente_debut;	/* un morceau est chargé, son premier son n'est pas sorti */
static bool sans_ecoute;	/* le passage au suivant n'est pas une écoute entière */
static bool en_pause;		/* ce que le moteur dit de lui-même */
static int echecs;		/* morceaux illisibles à la suite */
static int64_t pos_gardee;	/* position quand le moteur n'est pas chargé */
static int64_t t_pause, t_repos, t_sauve, t_recul;
static int delai_sortie = 60000, delai_liberation = 120000, delai_sauvegarde = 15000;
static char gain[8] = "no";

/* `sauver` : la reprise est écrite en base AVANT l'annonce, pour qu'un client
 * qui lit la base dès l'événement la trouve à jour. */
static void changer_etat_sauve(enum etat e, bool sauver)
{
	if (e == ET_PAUSE && lec.etat != ET_PAUSE)
		t_pause = mu_mono_ms();
	if (e == ET_ARRET || e == ET_PAUSE)
		t_repos = mu_mono_ms();
	lec.etat = e;
	if (sauver)
		lec_sauver();
	annoncer_etat();
}

static void changer_etat(enum etat e)
{
	changer_etat_sauve(e, false);
}

int64_t lec_position(void)
{
	if (mo_ouvert() && jeton_courant && !attente_debut) {
		int64_t p = mo_position();
		if (p >= 0)
			return p;
	}
	return pos_gardee;
}

static int64_t duree_en_base(int64_t morceau_id)
{
	sqlite3_stmt *s;
	int64_t d = 0;
	if (!morceau_id || sqlite3_prepare_v2(base, "SELECT duree_ms FROM morceau WHERE id = ?", -1, &s, NULL) != SQLITE_OK)
		return 0;
	sqlite3_bind_int64(s, 1, morceau_id);
	if (sqlite3_step(s) == SQLITE_ROW)
		d = sqlite3_column_int64(s, 0);
	sqlite3_finalize(s);
	return d;
}

static void compter_ecoute(int64_t morceau_id)
{
	sqlite3_stmt *s;
	if (!morceau_id || base_lecture_seule)
		return;
	if (sqlite3_prepare_v2(base, "UPDATE morceau SET ecoutes = ecoutes + 1, ecoute_le = ? WHERE id = ?",
			       -1, &s, NULL) != SQLITE_OK)
		return;
	sqlite3_bind_int64(s, 1, mu_maintenant());
	sqlite3_bind_int64(s, 2, morceau_id);
	sqlite3_step(s);
	sqlite3_finalize(s);
}

void lec_sauver(void)
{
	sqlite3_stmt *s;
	t_sauve = mu_mono_ms();
	if (base_lecture_seule)
		return;
	if (sqlite3_prepare_v2(base, "UPDATE reprise SET rang = ?, position_ms = ?, aleatoire = ?, repetition = ?,"
				     " origine = ?, version = ?, ecrit_le = ? WHERE id = 1", -1, &s, NULL) != SQLITE_OK)
		return;
	sqlite3_bind_int(s, 1, file_rang());
	sqlite3_bind_int64(s, 2, lec.etat == ET_ARRET ? 0 : lec_position());
	sqlite3_bind_int(s, 3, file.aleatoire);
	sqlite3_bind_int(s, 4, lec.repetition);
	sqlite3_bind_text(s, 5, file.origine, -1, SQLITE_STATIC);
	sqlite3_bind_int64(s, 6, file.version);
	sqlite3_bind_int64(s, 7, mu_maintenant());
	sqlite3_step(s);
	sqlite3_finalize(s);
}

static void oublier_suivant(void)
{
	if (pos_suivante >= 0 && mo_ouvert())
		mo_oublier();
	pos_suivante = -1;
	jeton_suivant = 0;
}

/* Charge d'avance le morceau qui suit, pour que le moteur l'enchaîne sans blanc. */
static void preparer_suivant(void)
{
	if (lec.repetition == REP_UN || pos_suivante >= 0 || !mo_ouvert() || !jeton_courant || lec.vitesse != 1)
		return;
	int p = file_suivante(false, lec.repetition == REP_TOUT);
	if (p < 0)
		return;
	uint64_t j = mo_preparer(file.e[file.ordre[p]].chemin);
	if (j) {
		jeton_suivant = j;
		pos_suivante = p;
	}
}

static void vitesse_normale(void)
{
	if (lec.vitesse == 1)
		return;
	lec.vitesse = 1;
	if (mo_ouvert()) {
		mo_vitesse(1);
		mo_muet(false);
	}
}

/* Arrête : le moteur est rendu, la file et le morceau courant restent. */
static void arreter(void)
{
	mo_fermer();
	jeton_courant = jeton_suivant = 0;
	pos_suivante = -1;
	attente_debut = false;
	lec.libere = false;
	lec.vitesse = 1;
	pos_gardee = 0;
	/* la base d'abord, l'annonce ensuite (vu sous ASan, plus lent) */
	changer_etat_sauve(ET_ARRET, true);
}

static void lancer(int64_t debut_ms)
{
	struct entree *e = file_courante();
	if (!e) {
		arreter();
		return;
	}
	if (!mo_ouvert() && mo_ouvrir(gain, lec.volume) < 0) {
		annoncer_erreur(e->chemin, "le moteur de lecture ne démarre pas");
		arreter();
		return;
	}
	pos_suivante = -1;
	jeton_suivant = 0;
	lec.vitesse = 1;
	lec.libere = false;
	lec.duree_ms = duree_en_base(e->morceau_id);
	pos_gardee = debut_ms;
	en_pause = false;
	sans_ecoute = false;
	mo_boucle(lec.repetition == REP_UN);
	jeton_courant = mo_charger(e->chemin, debut_ms);
	if (!jeton_courant) {
		annoncer_erreur(e->chemin, "le moteur refuse le morceau");
		arreter();
		return;
	}
	attente_debut = true;
	annoncer_morceau();
	changer_etat_sauve(ET_CHARGEMENT, true);
}

/* Fin de la file sans répétition : arrêt, le premier morceau redevient le courant. */
static void fin_de_file(void)
{
	file.courant = file.n ? 0 : -1;
	arreter();
	annoncer_morceau();
}

static void avancer(bool utilisateur)
{
	int p = file_suivante(utilisateur, lec.repetition == REP_TOUT);
	if (p < 0) {
		fin_de_file();
		return;
	}
	file.courant = p;
	lancer(0);
}

/* La lecture a été mise en pause par un appel : elle reprendra à sa fin, sauf si
 * quelqu'un y touche entre-temps (une pause, une lecture, un arrêt). */
static bool pause_appel;

void lec_jouer(void)
{
	pause_appel = false;
	echecs = 0;
	lancer(0);
}

void lec_appel(bool en_appel)
{
	if (en_appel) {
		if (lec.etat == ET_LECTURE || lec.etat == ET_CHARGEMENT) {
			lec_pause(true);
			pause_appel = true;
			fprintf(stderr, "zmusiqued : appel : pause\n");
		}
	} else if (pause_appel) {
		lec_pause(false);	/* remet pause_appel à faux */
		fprintf(stderr, "zmusiqued : fin d'appel : reprise\n");
	}
}

void lec_pause(bool pause)
{
	pause_appel = false;
	if (pause) {
		vitesse_normale();
		if (lec.etat == ET_LECTURE || lec.etat == ET_CHARGEMENT)
			mo_pause(true);
		return;
	}
	if (lec.libere || !mo_ouvert() || !jeton_courant) {
		/* moteur rendu, ou démon tout juste relancé : on repart de la position gardée */
		if (file_courante()) {
			echecs = 0;
			lancer(lec.etat == ET_ARRET ? 0 : pos_gardee);
		}
		return;
	}
	mo_pause(false);
}

void lec_reprendre(void)
{
	lec_pause(false);
}

void lec_bascule(void)
{
	lec_pause(lec.etat == ET_LECTURE || lec.etat == ET_CHARGEMENT);
}

void lec_arret(void)
{
	pause_appel = false;
	arreter();
}

void lec_suivant(void)
{
	int p = file_suivante(true, lec.repetition == REP_TOUT);
	if (p < 0)
		return;
	echecs = 0;
	if (pos_suivante == p && jeton_suivant && mo_ouvert() && !attente_debut && !lec.libere) {
		/* déjà chargé d'avance : le moteur y saute, sans rien rouvrir */
		sans_ecoute = true;
		vitesse_normale();
		if (en_pause)
			mo_pause(false);
		mo_passer();
		return;
	}
	file.courant = p;
	lancer(0);
}

void lec_precedent(void)
{
	if (!file.n)
		return;
	/* à plus de 3 s du début : on recommence le morceau */
	if (lec_position() > 3000) {
		lec_aller(0, false);
		return;
	}
	echecs = 0;
	file.courant = file_precedente(lec.repetition == REP_TOUT);
	lancer(0);
}

void lec_aller(int64_t ms, bool relatif)
{
	if (lec.libere || !mo_ouvert() || !jeton_courant || attente_debut) {
		if (lec.etat == ET_ARRET || !file_courante())
			return;
		pos_gardee = relatif ? pos_gardee + ms : ms;
		if (pos_gardee < 0)
			pos_gardee = 0;
		if (lec.duree_ms > 0 && pos_gardee > lec.duree_ms)
			pos_gardee = lec.duree_ms;
		annoncer_etat();
		annoncer_saut();
		lec_sauver();
		return;
	}
	mo_aller(ms, relatif);	/* le moteur répond « prêt » : l'état et le saut sont annoncés là */
}

/*
 * Avance et recul rapides (appui long). 2 et 4 : le moteur joue plus vite, la
 * hauteur corrigée, on entend où l'on est. -2 et -4 : le moteur ne sait pas
 * jouer à l'envers ; son coupé, un saut en arrière toutes les 250 ms.
 */
void lec_vitesse(int v)
{
	if (v != 1 && v != 2 && v != 4 && v != -2 && v != -4)
		return;
	if (v != 1 && (lec.etat != ET_LECTURE || !mo_ouvert()))
		return;
	if (v == lec.vitesse)
		return;
	if (v == 1) {
		vitesse_normale();
		preparer_suivant();
	} else {
		oublier_suivant();	/* l'enchaînement préparé reprendra à vitesse normale */
		lec.vitesse = v;
		mo_vitesse(v > 0 ? v : 1);
		mo_muet(v < 0);
		t_recul = mu_mono_ms();
	}
	annoncer_etat();
}

void lec_repetition(enum repetition r)
{
	if (r == lec.repetition)
		return;
	lec.repetition = r;
	oublier_suivant();
	if (mo_ouvert())
		mo_boucle(r == REP_UN);
	if ((lec.etat == ET_LECTURE || lec.etat == ET_PAUSE) && !attente_debut)
		preparer_suivant();
	annoncer_etat();
	lec_sauver();
}

void lec_aleatoire(bool actif)
{
	if (actif == file.aleatoire)
		return;
	file_aleatoire(actif);
	if (!base_lecture_seule)
		file_ecrire(base);
	lec_file_changee();
	annoncer_file();
	annoncer_etat();
	lec_sauver();
}

void lec_volume(double v)
{
	lec.volume = v < 0 ? 0 : v > 100 ? 100 : v;
	mo_volume(lec.volume);
	annoncer_etat();
}

void lec_file_changee(void)
{
	oublier_suivant();
	if ((lec.etat == ET_LECTURE || lec.etat == ET_PAUSE) && !attente_debut && !lec.libere)
		preparer_suivant();
}

void lec_moteur(void)
{
	struct mo_evenement e;
	while (mo_evenement(&e)) {
		switch (e.type) {
		case MO_DEBUT:
			if (!jeton_suivant || e.jeton != jeton_suivant)
				break;
			/* le morceau préparé commence : enchaînement, ou saut demandé */
			if (!sans_ecoute && file_courante())
				compter_ecoute(file_courante()->morceau_id);
			sans_ecoute = false;
			file.courant = pos_suivante;
			jeton_courant = e.jeton;
			jeton_suivant = 0;
			pos_suivante = -1;
			mo_oublier();	/* retire de la liste du moteur le morceau qui vient de finir */
			attente_debut = true;
			pos_gardee = 0;
			lec.duree_ms = file_courante() ? duree_en_base(file_courante()->morceau_id) : 0;
			vitesse_normale();
			annoncer_morceau();
			lec_sauver();
			break;
		case MO_PRET: {
			if (!jeton_courant)
				break;
			bool debut = attente_debut;
			if (debut) {
				attente_debut = false;
				echecs = 0;
			}
			int64_t d = mo_duree();
			if (d > 0)
				lec.duree_ms = d;
			changer_etat(en_pause ? ET_PAUSE : ET_LECTURE);
			if (debut)
				preparer_suivant();
			else
				annoncer_saut();
			break;
		}
		case MO_FIN:
			if (!jeton_courant || e.jeton != jeton_courant)
				break;
			if (e.fin == MO_FIN_NATURELLE) {
				echecs = 0;
				if (jeton_suivant)
					break;	/* le moteur enchaîne : la suite arrive par MO_DEBUT */
				if (file_courante())
					compter_ecoute(file_courante()->morceau_id);
				avancer(false);
			} else if (e.fin == MO_FIN_ERREUR) {
				struct entree *c = file_courante();
				annoncer_erreur(c ? c->chemin : "", e.texte[0] ? e.texte : "morceau illisible");
				if (jeton_suivant) {
					sans_ecoute = true;	/* le moteur passe de lui-même au morceau préparé */
					break;
				}
				if (++echecs >= 3 || file.n < 2) {
					echecs = 0;
					arreter();
				} else {
					avancer(false);
				}
			}
			break;
		case MO_PAUSE:
			en_pause = e.pause;
			if (lec.etat == ET_LECTURE && e.pause) {
				changer_etat_sauve(ET_PAUSE, true);
			} else if (lec.etat == ET_PAUSE && !e.pause && !lec.libere) {
				changer_etat(ET_LECTURE);
			}
			break;
		case MO_MORT:
			arreter();
			break;
		default:
			break;
		}
	}
}

static bool au_repos(void)
{
	return lec.etat == ET_ARRET || (lec.etat == ET_PAUSE && lec.libere);
}

int lec_delai_ms(void)
{
	int64_t t = mu_mono_ms(), echeance = -1;
#define AU_PLUS_TOT(x) do { int64_t v_ = (x); if (echeance < 0 || v_ < echeance) echeance = v_; } while (0)
	if (lec.etat == ET_LECTURE)
		AU_PLUS_TOT(t_sauve + delai_sauvegarde);
	if (lec.vitesse < 0)
		AU_PLUS_TOT(t_recul + PAS_RECUL_MS);
	if (lec.etat == ET_PAUSE && !lec.libere && mo_ouvert())
		AU_PLUS_TOT(t_pause + delai_liberation);
	if (au_repos() && !nb_clients)
		AU_PLUS_TOT(t_repos + delai_sortie);
#undef AU_PLUS_TOT
	if (echeance < 0)
		return -1;
	return echeance <= t ? 0 : (int)(echeance - t);
}

bool lec_echeances(void)
{
	int64_t t = mu_mono_ms();
	if (lec.vitesse < 0 && t >= t_recul + PAS_RECUL_MS) {
		/* -2 : 750 ms en arrière pendant que 250 ms s'écoulent, soit deux fois le temps réel */
		int64_t pas = lec.vitesse == -2 ? 750 : 1250, p = lec_position();
		t_recul = t;
		if (lec.etat != ET_LECTURE)
			vitesse_normale();
		else if (p <= pas)
			mo_aller(0, false);	/* au début : on y reste */
		else
			mo_aller(-pas, true);
	}
	if (lec.etat == ET_LECTURE && t >= t_sauve + delai_sauvegarde)
		lec_sauver();
	if (lec.etat == ET_PAUSE && !lec.libere && mo_ouvert() && t >= t_pause + delai_liberation) {
		/* longue pause : rien ne doit rester chargé */
		pos_gardee = lec_position();
		mo_fermer();
		jeton_courant = jeton_suivant = 0;
		pos_suivante = -1;
		attente_debut = false;
		lec.libere = true;
		lec.vitesse = 1;
		t_repos = t;
		annoncer_etat();
		lec_sauver();
	}
	if (au_repos() && !nb_clients && t >= t_repos + delai_sortie)
		return false;
	return true;
}

void lec_repos(void)
{
	t_repos = mu_mono_ms();
}

static int delai_env(const char *nom, int defaut)
{
	const char *v = getenv(nom);
	return v && atoi(v) > 0 ? atoi(v) : defaut;
}

void lec_init(void)
{
	sqlite3_stmt *s;
	int rang = -1, aleatoire = 0;
	/* Délais raccourcis par les bancs seulement. */
	delai_sortie = delai_env("ZMUSIQUE_DELAI_SORTIE_MS", delai_sortie);
	delai_liberation = delai_env("ZMUSIQUE_DELAI_LIBERATION_MS", delai_liberation);
	delai_sauvegarde = delai_env("ZMUSIQUE_DELAI_SAUVEGARDE_MS", delai_sauvegarde);

	if (sqlite3_prepare_v2(base, "SELECT rang, position_ms, aleatoire, repetition, origine, version"
				     " FROM reprise WHERE id = 1", -1, &s, NULL) == SQLITE_OK) {
		if (sqlite3_step(s) == SQLITE_ROW) {
			rang = sqlite3_column_int(s, 0);
			pos_gardee = sqlite3_column_int64(s, 1);
			aleatoire = sqlite3_column_int(s, 2);
			int r = sqlite3_column_int(s, 3);
			lec.repetition = r == REP_TOUT || r == REP_UN ? (enum repetition)r : REP_NON;
			const char *o = (const char *)sqlite3_column_text(s, 4);
			snprintf(file.origine, sizeof(file.origine), "%s", o ? o : "");
			file.version = sqlite3_column_int64(s, 5);
		}
		sqlite3_finalize(s);
	}
	/* Réglage de l'interface : gain « non », « morceau » ou « album ». */
	if (sqlite3_prepare_v2(base, "SELECT valeur FROM reglage WHERE cle = 'gain'", -1, &s, NULL) == SQLITE_OK) {
		if (sqlite3_step(s) == SQLITE_ROW) {
			const char *v = (const char *)sqlite3_column_text(s, 0);
			if (v && !strcmp(v, "morceau"))
				snprintf(gain, sizeof(gain), "track");
			else if (v && !strcmp(v, "album"))
				snprintf(gain, sizeof(gain), "album");
		}
		sqlite3_finalize(s);
	}
	int64_t version = file.version;
	file_lire(base, rang, aleatoire != 0);
	file.version = version;
	t_repos = t_sauve = mu_mono_ms();
	if (file_courante()) {
		/* Une file retrouvée : en pause, moteur non chargé, prête à reprendre où elle en était. */
		lec.etat = ET_PAUSE;
		lec.libere = true;
		lec.duree_ms = duree_en_base(file_courante()->morceau_id);
	} else {
		pos_gardee = 0;
	}
}

void lec_fin(void)
{
	if (lec.etat == ET_LECTURE || lec.etat == ET_CHARGEMENT || (lec.etat == ET_PAUSE && !lec.libere))
		pos_gardee = lec_position();
	lec_sauver();
	mo_fermer();
}
