// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, les échéances et la sonnerie : ce qui est échu, le son, l'écran
 * demandé au shell, les deux minuteries, la tuile.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include "interne.h"
#include "sortie.h"
#include "langue.h"

struct za_alarme alarmes[ZA_MAX_ALARMES];
int n_alarmes;
struct za_minuteur minuteurs[ZA_MAX_MINUTEURS];
int n_minuteurs;
struct client clients[MAX_CLIENTS];

int fd_mur = -1, fd_boot = -1;
bool reveil_mur, reveil_boot;
bool en_appel;
long long son_relance_ms;	/* relance du lecteur mort (Z1), sur CLOCK_BOOTTIME */
int n_relances;
bool sans_son_dit;
bool attente_heure;		/* une échéance en retard gardée faute d'heure sûre (Z2) */
bool base_en_retard;
int fd_ino = -1;
char boot_id[40];

/* la sonnerie en cours : phases de son, écran demandé au shell */
long long son_fin_ms, son_reprise_ms;
int n_auto;
bool ecran_alarme, nouvelle_sonnerie;
/* durées des phases ; le banc les raccourcit (ZALARMD_BANC_SON_MS, _MINUTE_MS) */
long long phase_ms = ZA_SON_S * 1000LL, minute_ms = 60000;

unsigned change;
long long annoncee = -1;
char vide[1];

/* ---- petits outils -------------------------------------------------------- */

struct za_alarme *alarme_par_id(long long id)
{
	for (int i = 0; i < n_alarmes; i++)
		if (alarmes[i].id == id)
			return &alarmes[i];
	return NULL;
}

struct za_alarme *alarme_par_cle(const char *proprio, const char *cle)
{
	for (int i = 0; i < n_alarmes; i++)
		if (!strcmp(alarmes[i].proprio, proprio) && !strcmp(alarmes[i].cle, cle))
			return &alarmes[i];
	return NULL;
}

struct za_minuteur *minuteur_par_id(long long id)
{
	for (int i = 0; i < n_minuteurs; i++)
		if (minuteurs[i].id == id)
			return &minuteurs[i];
	return NULL;
}

bool proprio_valable(const char *s)
{
	size_t n = strlen(s);

	return n >= 1 && n < sizeof(((struct za_alarme *)0)->proprio)
		&& strspn(s, "abcdefghijklmnopqrstuvwxyz0123456789._-") == n
		&& s[0] != '-' && s[0] != '.';
}

/* une clé donnée par une appli ; « # » en tête est réservé aux clés données ici */
bool cle_valable(const char *s)
{
	size_t n = strlen(s);

	return n >= 1 && n < sizeof(((struct za_alarme *)0)->cle) && s[0] != '#' && za_texte_propre(s);
}

bool son_valable(const char *s)
{
	if (!za_texte_propre(s) || s[0] == '-')
		return false;
	return !s[0] || s[0] == '/' || !strchr(s, '/');
}

/*
 * Une écriture en base qui échoue (disque plein, base verrouillée) n'est
 * jamais tue : dite au journal, et tout l'état est réécrit au prochain
 * événement jusqu'à ce que ça passe (revue du shell 16, Z5).
 */
static void ecriture_ratee(const char *quoi, long long id)
{
	if (!base_en_retard)
		za_dit("base : écriture refusée (%s %lld) ; l'état sera réécrit au prochain événement", quoi, id);
	base_en_retard = true;
}

void sauve_alarme(struct za_alarme *a)
{
	if (za_base_ecrit_alarme(a) < 0)
		ecriture_ratee("alarme", a->id);
	change |= CH_ALARMES;
}

void sauve_minuteur(struct za_minuteur *m)
{
	if (za_base_ecrit_minuteur(m) < 0)
		ecriture_ratee("minuteur", m->id);
	change |= CH_MINUTEURS;
}

/* tout l'état réécrit, après une écriture refusée */
static void rattrape_base(void)
{
	bool bon = true;

	if (!base_en_retard)
		return;
	for (int i = 0; i < n_alarmes && bon; i++)
		bon = za_base_ecrit_alarme(&alarmes[i]) == 0;
	for (int i = 0; i < n_minuteurs && bon; i++)
		bon = za_base_ecrit_minuteur(&minuteurs[i]) == 0;
	if (bon) {
		base_en_retard = false;
		za_dit("base : état réécrit, rattrapée");
	}
}

void heure_locale(long long t, int *h, int *m)
{
	time_t tt = (time_t)t;
	struct tm tm;

	localtime_r(&tt, &tm);
	*h = tm.tm_hour;
	*m = tm.tm_min;
}

/* ---- sonnerie ------------------------------------------------------------- */

bool quelque_chose_sonne(void)
{
	for (int i = 0; i < n_alarmes; i++)
		if (alarmes[i].sonne_le)
			return true;
	for (int i = 0; i < n_minuteurs; i++)
		if (minuteurs[i].etat == ZA_SONNE)
			return true;
	return false;
}

/* « a3,m1 » : ce qui sonne, la plus ancienne sonnerie d'abord ; « 0 » si rien */
void refs_sonnerie(char *out, size_t taille)
{
	long long fait = 0;
	size_t n = 0;

	out[0] = 0;
	for (;;) {
		long long mieux = LLONG_MAX;
		char type = 0;

		for (int i = 0; i < n_alarmes; i++)
			if (alarmes[i].sonne_le > fait && alarmes[i].sonne_le < mieux) {
				mieux = alarmes[i].sonne_le;
				type = 'a';
			}
		for (int i = 0; i < n_minuteurs; i++)
			if (minuteurs[i].etat == ZA_SONNE && minuteurs[i].sonne_le > fait
			    && minuteurs[i].sonne_le < mieux) {
				mieux = minuteurs[i].sonne_le;
				type = 'm';
			}
		if (!type)
			break;
		/* ex æquo : tous ceux de cet instant, dans l'ordre des tables */
		for (int i = 0; i < n_alarmes && n + 24 < taille; i++)
			if (alarmes[i].sonne_le == mieux)
				n += (size_t)snprintf(out + n, taille - n, "%sa%lld", n ? "," : "", alarmes[i].id);
		for (int i = 0; i < n_minuteurs && n + 24 < taille; i++)
			if (minuteurs[i].etat == ZA_SONNE && minuteurs[i].sonne_le == mieux)
				n += (size_t)snprintf(out + n, taille - n, "%sm%lld", n ? "," : "", minuteurs[i].id);
		fait = mieux;
	}
	if (!n)
		snprintf(out, taille, "0");
}

/* le son de la plus ancienne alarme qui sonne ; "" pour un minuteur */
const char *son_voulu(void)
{
	const struct za_alarme *choix = NULL;

	for (int i = 0; i < n_alarmes; i++)
		if (alarmes[i].sonne_le && (!choix || alarmes[i].sonne_le < choix->sonne_le))
			choix = &alarmes[i];
	return choix ? choix->son : "";
}

/* la plus courte durée de report parmi les alarmes qui sonnent, 0 si aucune n'en permet */
int report_voulu(void)
{
	int r = 0;

	for (int i = 0; i < n_alarmes; i++)
		if (alarmes[i].sonne_le && alarmes[i].report_min && (!r || alarmes[i].report_min < r))
			r = alarmes[i].report_min;
	return r;
}

/* l'alarme qui sonne veut-elle vibrer ? (un minuteur vibre toujours) */
static bool vib_voulue(void)
{
	for (int i = 0; i < n_alarmes; i++)
		if (alarmes[i].sonne_le && alarmes[i].vibration)
			return true;
	for (int i = 0; i < n_minuteurs; i++)
		if (minuteurs[i].etat == ZA_SONNE)
			return true;
	return false;
}

/* le son manque : dit une fois par sonnerie, à l'écran et au journal */
static void sans_son(void)
{
	if (sans_son_dit)
		return;
	sans_son_dit = true;
	za_notifie(za_mot(ZM_APPLI), za_mot(ZM_SANS_SON), za_mot(ZM_SANS_SON_T));
}

/* le son, et le vibreur si l'alarme le veut ou si le son manque (revue du shell 16, Z7) */
static void son_lance(void)
{
	if (en_appel)
		return;
	if (!za_son_joue() && !za_son_demarre(son_voulu()))
		sans_son();
	if (vib_voulue() || !za_son_joue())
		za_vib_demarre();
}

static void tout_se_tait(void)
{
	za_son_arrete();
	za_vib_arrete();
	son_relance_ms = 0;
}

void phase_debut(long long boot)
{
	if (en_appel) {
		/* un appel passe avant : pas de son par-dessus ; il viendra à la fin de l'appel */
		son_fin_ms = son_reprise_ms = 0;
		return;
	}
	n_relances = 0;
	son_relance_ms = 0;
	son_lance();
	son_fin_ms = boot + phase_ms;
	son_reprise_ms = 0;
}

/*
 * Le lecteur s'est arrêté sur une faute pendant une phase de son (PipeWire
 * pas prêt, relancé, sortie occupée) : relancé après 2 s, trois fois au
 * plus ; ensuite « sans son » est dit et le vibreur prend le relais
 * (revue du shell 16, Z1 : jamais une sonnerie muette sans le dire).
 */
void son_mort(void)
{
	if (!son_fin_ms || en_appel)
		return;
	if (n_relances < 3) {
		n_relances++;
		son_relance_ms = za_boot_ms() + 2000;
		za_dit("son : relance %d sur 3 dans 2 s", n_relances);
		return;
	}
	za_dit("son : le lecteur s'arrête encore, abandon ; vibreur en secours");
	sans_son();
	za_vib_demarre();
}

/*
 * Fin d'une phase de son (5 min sans réponse, ou Power et volume) : le son
 * se tait, l'écran reste. Le son reprend seul après la durée de report,
 * trois fois au plus (question 5 de l'étude, recommandation suivie).
 */
void phase_fin(long long boot)
{
	int report = report_voulu();

	tout_se_tait();
	son_fin_ms = 0;
	son_reprise_ms = 0;
	if (report && n_auto < ZA_AUTO_MAX) {
		n_auto++;
		son_reprise_ms = boot + report * minute_ms;
	}
	change |= CH_SONNERIE;
}

/*
 * Pendant une sonnerie seulement, l'état du modem est suivi (inotify sur son
 * dossier) : un appel en cours coupe le son, sa fin le rend. Au repos, rien
 * n'est suivi : aucun réveil quand le modem réécrit son état.
 */
static void suit_appel(bool sonnerie)
{
	static int veille = -1;
	char dossier[256];
	bool appel;

	if (sonnerie && veille < 0 && fd_ino >= 0) {
		snprintf(dossier, sizeof(dossier), "%s", za_etat_modem());
		if (strrchr(dossier, '/'))
			*strrchr(dossier, '/') = 0;
		veille = inotify_add_watch(fd_ino, dossier, IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE);
	} else if (!sonnerie && veille >= 0) {
		inotify_rm_watch(fd_ino, veille);
		veille = -1;
	}
	appel = sonnerie && za_appel_en_cours();
	if (appel == en_appel)
		return;
	en_appel = appel;
	change |= CH_SONNERIE;
	if (appel) {
		za_dit("appel en cours : le son de l'alarme se tait");
		tout_se_tait();
		son_fin_ms = son_reprise_ms = 0;
	} else if (sonnerie) {
		za_dit("appel fini : le son de l'alarme reprend");
		n_auto = 0;
		phase_debut(za_boot_ms());
	}
}

void sonnerie_suit(long long boot)
{
	char refs[256];

	suit_appel(quelque_chose_sonne());
	if (!quelque_chose_sonne()) {
		if (ecran_alarme) {
			tout_se_tait();
			za_ctl("alarm_screen end");
			ecran_alarme = false;
			change |= CH_SONNERIE;
		}
		son_fin_ms = son_reprise_ms = son_relance_ms = 0;
		n_auto = 0;
		nouvelle_sonnerie = false;
		sans_son_dit = false;
		return;
	}
	if (son_relance_ms && boot >= son_relance_ms) {
		son_relance_ms = 0;
		if (son_fin_ms && !en_appel && !za_son_joue()) {
			if (za_son_demarre(son_voulu()))
				za_dit("son : relancé");
			else
				son_mort();	/* pas de fichier, pas de fork : compte comme une faute */
			if (!za_son_joue())
				za_vib_demarre();
		}
	}
	if (nouvelle_sonnerie) {
		nouvelle_sonnerie = false;
		sans_son_dit = false;
		n_auto = 0;
		refs_sonnerie(refs, sizeof(refs));
		za_ctl("screen on");
		za_ctl("alarm_screen %s", refs);
		ecran_alarme = true;
		phase_debut(boot);
		change |= CH_SONNERIE;
	}
	if (son_fin_ms && boot >= son_fin_ms)
		phase_fin(boot);
	if (son_reprise_ms && boot >= son_reprise_ms) {
		za_ctl("screen on");
		phase_debut(boot);
		change |= CH_SONNERIE;
	}
}

void sonne_alarme(struct za_alarme *a, long long maintenant)
{
	a->sonne_le = maintenant;
	nouvelle_sonnerie = true;
	za_dit("sonne : alarme %lld (%02d:%02d) « %s »", a->id, a->heure, a->minute, a->libelle);
}

/* la sonnerie ou le report en cours est terminé ; une alarme d'une fois se désactive */
void fin_alarme(struct za_alarme *a)
{
	a->sonne_le = a->report_le = a->origine_le = 0;
	if (!a->jours)
		a->active = 0;
}

void manquee(const struct za_alarme *a, long long quand)
{
	char texte[160], heure[24];
	int h, m;

	heure_locale(quand, &h, &m);
	za_heure(heure, sizeof(heure), h, m);
	za_remplit(texte, sizeof(texte), za_mot(ZM_MANQUEE_T), heure);
	za_notifie(za_mot(ZM_APPLI), a->libelle[0] ? a->libelle : za_mot(ZM_MANQUEE), texte);
	za_dit("manquée : alarme %lld, prévue à %lld", a->id, quand);
}

/* ---- échéances ------------------------------------------------------------- */

/*
 * Une échéance passée de plus de 10 min alors que l'heure n'est pas sûre
 * (RTC fausse au démarrage, pas encore de synchronisation) : rien n'est
 * déclaré manqué ni désactivé ; elle attend l'heure sûre ou le saut d'heure
 * qui la corrigera (revue du shell 16, Z2). Rend vrai si elle attend.
 */
static bool attend_heure(const struct za_alarme *a, long long quand, long long maintenant, bool sure)
{
	if (sure || maintenant - quand < ZA_MANQUE_S)
		return false;
	if (!attente_heure)
		za_dit("heure non sûre : alarme %lld en retard de %lld min, gardée en attente (ni sonnée, ni manquée)",
		       a->id, (maintenant - quand) / 60);
	attente_heure = true;
	return true;
}

void traite_alarmes(long long maintenant)
{
	bool sure = za_heure_sure(), attente = false;

	for (int i = 0; i < n_alarmes; i++) {
		struct za_alarme *a = &alarmes[i], essai;
		long long p, dernier = 0;
		bool touche = false;

		if (!a->active)
			continue;
		touche = za_recale(a, maintenant);
		if (a->report_le && a->report_le <= maintenant) {
			long long r = a->report_le;

			if (attend_heure(a, r, maintenant, sure)) {
				attente = true;
				if (touche)
					sauve_alarme(a);
				continue;
			}
			a->report_le = 0;
			if (maintenant - r < ZA_MANQUE_S) {
				sonne_alarme(a, maintenant);
			} else {
				manquee(a, r);
				fin_alarme(a);
			}
			touche = true;
		}
		/* toutes les occurrences passées : seule la dernière compte (calcul sur une copie) */
		essai = *a;
		for (int n = 0; n < 4000; n++) {
			p = za_occurrence_reguliere(&essai);
			if (!p || p > maintenant)
				break;
			dernier = p;
			essai.traite_le = p;
		}
		if (dernier && attend_heure(a, dernier, maintenant, sure)) {
			attente = true;
			dernier = 0;
		} else if (dernier) {
			a->traite_le = essai.traite_le;
		}
		if (dernier) {
			if (maintenant - dernier < ZA_MANQUE_S) {
				a->origine_le = dernier;
				a->report_le = 0;
				sonne_alarme(a, maintenant);
			} else {
				manquee(a, dernier);
				if (!a->sonne_le && !a->report_le)
					fin_alarme(a);
			}
			touche = true;
		}
		if (touche)
			sauve_alarme(a);
	}
	if (attente_heure && !attente)
		za_dit("heure sûre ou corrigée : plus d'échéance en attente");
	attente_heure = attente;
}

void traite_minuteurs(long long maintenant, long long boot)
{
	for (int i = 0; i < n_minuteurs; i++) {
		struct za_minuteur *m = &minuteurs[i];

		if (m->etat != ZA_EN_MARCHE || m->fin_boot_ms > boot)
			continue;
		m->etat = ZA_SONNE;
		m->sonne_le = maintenant;
		m->fin_boot_ms = m->fin_utc = m->restant_ms = 0;
		nouvelle_sonnerie = true;
		za_dit("sonne : minuteur %lld « %s »", m->id, m->libelle);
		sauve_minuteur(m);
	}
}

/* l'heure murale de fin d'un minuteur en marche */
long long fin_murale(const struct za_minuteur *m, long long maintenant, long long boot)
{
	return maintenant + (m->fin_boot_ms - boot + 999) / 1000;
}

/*
 * La tuile vivante : un fichier réécrit seulement sur un changement, jamais
 * un compte à rebours (etude-06-horloge.md 3.7). Rien de relatif au jour
 * (« demain ») : le fichier resterait faux après minuit sans un réveil de
 * plus ; le jour de la semaine et sa date restent vrais.
 */
void tuile(long long maintenant, long long boot, long long prochaine)
{
	char heure[24];
	const struct za_alarme *a = NULL;
	const struct za_minuteur *mn = NULL;
	char t[700] = "";
	size_t n = 0;
	int h, m;

	for (int i = 0; i < n_alarmes && prochaine; i++)
		if (!a && !alarmes[i].sonne_le && za_prochaine(&alarmes[i]) == prochaine)
			a = &alarmes[i];
	for (int i = 0; i < n_minuteurs; i++)
		if (minuteurs[i].etat == ZA_EN_MARCHE && (!mn || minuteurs[i].fin_boot_ms < mn->fin_boot_ms))
			mn = &minuteurs[i];
	if (a) {
		time_t ta = (time_t)prochaine;
		struct tm quand;

		localtime_r(&ta, &quand);
		za_heure(heure, sizeof(heure), quand.tm_hour, quand.tm_min);
		n += (size_t)snprintf(t + n, sizeof(t) - n, "title=%s\nvalue=%s\nline=%s %d\n",
				      za_mot(ZM_PROCHAINE), heure, za_jour((quand.tm_wday + 6) % 7), quand.tm_mday);
		if (a->libelle[0])
			n += (size_t)snprintf(t + n, sizeof(t) - n, "line=%s\n", a->libelle);
	}
	if (mn) {
		heure_locale(fin_murale(mn, maintenant, boot), &h, &m);
		za_heure(heure, sizeof(heure), h, m);
		if (a) {
			char fin[96];

			za_remplit(fin, sizeof(fin), za_mot(ZM_MINUTEUR_FIN), heure);
			n += (size_t)snprintf(t + n, sizeof(t) - n, "line=%s\n", fin);
		} else {
			n += (size_t)snprintf(t + n, sizeof(t) - n, "title=%s\nvalue=%s\n", za_mot(ZM_MINUTEUR), heure);
			if (mn->libelle[0])
				n += (size_t)snprintf(t + n, sizeof(t) - n, "line=%s\n", mn->libelle);
		}
		n += (size_t)snprintf(t + n, sizeof(t) - n, "badge=play\n");
	}
	za_tuile(ZA_PROPRIO_DEFAUT, t);
}


/*
 * L'état du réveil depuis la veille, recalculé à chaque événement (la RTC peut
 * arriver après le service : rtc-s5m chargé par zsocle-b1lte). Chaque
 * changement est dit dans le journal : le service ne se tait jamais.
 */
const char *reveil_suit(void)
{
	static char dit[24];
	const char *etat = za_reveil_etat(reveil_mur && reveil_boot);

	if (strcmp(etat, dit)) {
		snprintf(dit, sizeof(dit), "%s", etat);
		za_dit("%s", za_reveil_phrase(etat));
		change |= CH_ALARMES;	/* l'Horloge relit status et montre l'avertissement */
	}
	return etat;
}

/*
 * $XDG_RUNTIME_DIR/zalarmd-prochaine, pour la veille (shell 12) : ne pas
 * endormir le téléphone à moins de 60 s d'une échéance (etude-veille.md),
 * et savoir si zalarmd saura l'en sortir. Réécrit seulement s'il change ;
 * retiré quand plus rien n'est armé.
 *	alarme=<époque UTC ou 0>
 *	minuteur=<époque UTC ou 0>
 *	reveil=<alarm | sans-droit | sans-rtc | rtc-sans-reveil>
 */
static void publie_prochaine(long long alarme, long long minuteur)
{
	char t[160] = "";

	if (alarme || minuteur)
		snprintf(t, sizeof(t), "alarme=%lld\nminuteur=%lld\nreveil=%s\n", alarme, minuteur, reveil_suit());
	za_publie("zalarmd-prochaine", t);
}

void diffuse(void)
{
	char ligne[64];

	if (!change)
		return;
	snprintf(ligne, sizeof(ligne), "changed%s%s%s\n", change & CH_ALARMES ? " alarms" : "",
		 change & CH_MINUTEURS ? " timers" : "", change & CH_SONNERIE ? " ring" : "");
	change = 0;
	for (int i = 0; i < MAX_CLIENTS; i++)
		if (clients[i].fd && clients[i].veille)
			ecrit_client(&clients[i], ligne, strlen(ligne));
}

/*
 * Tout ce qui doit suivre un événement : traiter ce qui est échu, tenir la
 * sonnerie, armer les deux minuteries sur la plus proche échéance, tenir la
 * tuile, prévenir les clients.
 */
void recalcule(void)
{
	long long maintenant = za_maintenant(), boot = za_boot_ms();
	long long pa = 0, pb = 0;
	bool minuteur_en_marche = false;

	rattrape_base();
	traite_alarmes(maintenant);
	traite_minuteurs(maintenant, boot);
	sonnerie_suit(boot);
	for (int i = 0; i < n_alarmes; i++) {
		long long p = za_prochaine(&alarmes[i]);

		/* une échéance en attente d'heure sûre (Z2) est passée : elle n'arme rien */
		if (p && p > maintenant && (!pa || p < pa))
			pa = p;
	}
	for (int i = 0; i < n_minuteurs; i++)
		if (minuteurs[i].etat == ZA_EN_MARCHE) {
			minuteur_en_marche = true;
			if (!pb || minuteurs[i].fin_boot_ms < pb)
				pb = minuteurs[i].fin_boot_ms;
		}
	if (son_fin_ms && (!pb || son_fin_ms < pb))
		pb = son_fin_ms;
	if (son_reprise_ms && (!pb || son_reprise_ms < pb))
		pb = son_reprise_ms;
	if (son_relance_ms && (!pb || son_relance_ms < pb))
		pb = son_relance_ms;
	/* Sans alarme mais avec un minuteur en marche, la minuterie murale est
	 * armée très loin : elle ne sert qu'à apprendre un saut d'heure
	 * (TFD_TIMER_CANCEL_ON_SET), pour tenir l'heure de fin affichée.
	 * Une échéance attend l'heure sûre (Z2) : un regard par minute, pas
	 * plus, jusqu'à ce que l'heure soit sûre ou corrigée. */
	{
		long long mur = pa ? pa : minuteur_en_marche ? maintenant + SENTINELLE_S : 0;

		if (attente_heure && (!mur || mur > maintenant + 60))
			mur = maintenant + 60;
		za_minuterie_arme(fd_mur, true, mur);
	}
	za_minuterie_arme(fd_boot, false, pb);
	if (pa != annoncee) {
		annoncee = pa;
		if (pa)
			za_dit("armée pour %lld (dans %lld s)%s", pa, pa - maintenant,
			       za_heure_sure() ? "" : ", heure non sûre");
		else
			za_dit("aucune alarme armée");
	}
	tuile(maintenant, boot, pa);
	{
		long long pm = 0;

		for (int i = 0; i < n_minuteurs; i++)
			if (minuteurs[i].etat == ZA_EN_MARCHE) {
				long long f = fin_murale(&minuteurs[i], maintenant, boot);

				if (!pm || f < pm)
					pm = f;
			}
		publie_prochaine(pa, pm);
	}
	diffuse();
}

/* l'heure murale a sauté : l'heure de fin gardée des minuteurs en marche est refaite */
void saut_d_heure(void)
{
	long long maintenant = za_maintenant(), boot = za_boot_ms();

	za_dit("l'heure a sauté : recalcul");
	for (int i = 0; i < n_minuteurs; i++)
		if (minuteurs[i].etat == ZA_EN_MARCHE) {
			minuteurs[i].fin_utc = fin_murale(&minuteurs[i], maintenant, boot);
			sauve_minuteur(&minuteurs[i]);
		}
	change |= CH_ALARMES;
	annoncee = -1;
}

/* Au lancement : ce qui était en cours quand le service s'est arrêté. */
void reprise(void)
{
	long long maintenant = za_maintenant(), boot = za_boot_ms();

	za_boot_id(boot_id, sizeof(boot_id));
	for (int i = 0; i < n_alarmes; i++) {
		struct za_alarme *a = &alarmes[i];

		if (!a->sonne_le)
			continue;
		if (a->sonne_le <= maintenant && maintenant - a->sonne_le < ZA_MANQUE_S) {
			nouvelle_sonnerie = true;	/* elle sonnait il y a peu : elle reprend */
		} else {
			fin_alarme(a);
			sauve_alarme(a);
		}
	}
	for (int i = 0; i < n_minuteurs; i++) {
		struct za_minuteur *m = &minuteurs[i];
		bool fini = false;

		if (m->etat == ZA_SONNE) {
			if (m->sonne_le <= maintenant && maintenant - m->sonne_le < ZA_MANQUE_S) {
				nouvelle_sonnerie = true;
				continue;
			}
			m->etat = ZA_ARRETE;
			m->sonne_le = 0;
			sauve_minuteur(m);
			continue;
		}
		if (m->etat != ZA_EN_MARCHE)
			continue;
		if (!boot_id[0] || strcmp(m->demarrage, boot_id)) {
			/* le téléphone a redémarré : il ne reste que l'heure murale */
			long long reste = m->fin_utc - maintenant;

			if (reste > 0) {
				m->fin_boot_ms = boot + reste * 1000;
				snprintf(m->demarrage, sizeof(m->demarrage), "%s", boot_id);
				sauve_minuteur(m);
			} else {
				fini = true;
			}
		} else if (boot - m->fin_boot_ms >= ZA_MANQUE_S * 1000LL) {
			fini = true;
		}
		if (fini) {
			m->etat = ZA_ARRETE;
			m->fin_boot_ms = m->fin_utc = m->restant_ms = 0;
			sauve_minuteur(m);
			za_notifie(za_mot(ZM_APPLI), m->libelle[0] ? m->libelle : za_mot(ZM_FINI), za_mot(ZM_FINI_T));
			za_dit("minuteur %lld terminé pendant l'arrêt", m->id);
		}
	}
}
