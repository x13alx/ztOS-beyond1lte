// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : le démon de lecture de Musique, son socket et sa boucle.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Étude : docs/etudes/etude-06-musique.md § 3.1. Contrat du socket : PROTOCOLE.md.
 *
 * Un fil, un poll(). Lancé à la première lecture (par l'interface, ou par le bus
 * de session quand un casque demande la lecture), il sort de lui-même quand il
 * n'y a plus rien à jouer : au repos, aucun processus. L'interface peut être
 * fermée ou tuée sans couper le son.
 *
 * Modèle lu en entier avant d'écrire : zroovd.c de l'amont (Zerone-Laboratories/ztOS,
 * 39d6a59). Repris en idée : un seul poll sans minuterie au repos, pas de tic de
 * position, moteur rendu après une longue pause, sortie spontanée. À nous : la
 * bibliothèque et la file en base, la reprise, le protocole en lignes de texte.
 */
#include "demon.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#define MAX_CLIENTS 8

struct client {
	int fd;
	char tampon[8192];
	size_t n;
};

sqlite3 *base;
bool base_lecture_seule;
int nb_clients;

static struct client clients[MAX_CLIENTS];
static volatile sig_atomic_t sortir;

static const char *const noms_etat[] = { "arret", "chargement", "lecture", "pause" };
static const char *const noms_repetition[] = { "non", "tout", "un" };

/* ------------------------------------------------------------ vers les clients */

static void envoyer(struct client *c, const char *ligne)
{
	size_t n = strlen(ligne);
	char *l = malloc(n + 1);
	if (!l)
		return;
	memcpy(l, ligne, n);
	l[n] = '\n';
	/* Un client qui ne suit pas perd son socket : le démon n'attend jamais. */
	if (send(c->fd, l, n + 1, MSG_NOSIGNAL | MSG_DONTWAIT) != (ssize_t)(n + 1))
		shutdown(c->fd, SHUT_RDWR);
	free(l);
}

static void diffuser(const char *ligne)
{
	for (int i = 0; i < nb_clients; i++)
		envoyer(&clients[i], ligne);
}

static void ligne_etat(char *l, size_t n)
{
	struct entree *e = file_courante();
	/* `a` : l'instant (CLOCK_MONOTONIC, ms) où `pos` était vraie. Pas de tic de position. */
	snprintf(l, n, "etat %s rang=%d morceau=%lld pos=%lld a=%lld duree=%lld alea=%d rep=%s vitesse=%d"
		       " volume=%d file=%lld n=%d",
		 noms_etat[lec.etat], file_rang(), e ? (long long)e->morceau_id : 0LL,
		 (long long)lec_position(), (long long)mu_mono_ms(), (long long)lec.duree_ms,
		 file.aleatoire, noms_repetition[lec.repetition], lec.vitesse, (int)(lec.volume + 0.5),
		 (long long)file.version, file.n);
}

static void ligne_file(char *l, size_t n)
{
	snprintf(l, n, "file version=%lld n=%d origine=%s", (long long)file.version, file.n, file.origine);
}

void annoncer_etat(void)
{
	static enum etat avant_etat = ET_ARRET;
	static enum repetition avant_repetition = REP_NON;
	static bool avant_aleatoire;
	static int avant_vitesse = 1;
	static int avant_volume = 100;
	char l[320];
	ligne_etat(l, sizeof(l));
	diffuser(l);
	/* MPRIS : un signal par changement réel, jamais pour la position. « chargement » y vaut « lecture ». */
	bool joue = lec.etat == ET_LECTURE || lec.etat == ET_CHARGEMENT;
	bool jouait = avant_etat == ET_LECTURE || avant_etat == ET_CHARGEMENT;
	if (joue != jouait || (lec.etat == ET_ARRET) != (avant_etat == ET_ARRET))
		mpris_change("PlaybackStatus");
	if (lec.repetition != avant_repetition)
		mpris_change("LoopStatus");
	if (file.aleatoire != avant_aleatoire)
		mpris_change("Shuffle");
	if (lec.vitesse != avant_vitesse)
		mpris_change("Rate");
	if ((int)(lec.volume + 0.5) != avant_volume)
		mpris_change("Volume");
	avant_etat = lec.etat;
	avant_repetition = lec.repetition;
	avant_aleatoire = file.aleatoire;
	avant_vitesse = lec.vitesse;
	avant_volume = (int)(lec.volume + 0.5);
}

void annoncer_file(void)
{
	char l[200];
	ligne_file(l, sizeof(l));
	diffuser(l);
}

void annoncer_morceau(void)
{
	mpris_change("Metadata");
}

void annoncer_saut(void)
{
	mpris_saut();
}

void annoncer_erreur(const char *chemin, const char *raison)
{
	char l[1400];
	snprintf(l, sizeof(l), "erreur %s\t%s", raison, chemin ? chemin : "");
	for (char *p = l; *p; p++)
		if (*p == '\n' || *p == '\r')
			*p = ' ';
	fprintf(stderr, "zmusiqued : %s : %s\n", chemin ? chemin : "", raison);
	diffuser(l);
}

/* ------------------------------------------------------------- les commandes */

static void file_enregistrer(void)
{
	if (!base_lecture_seule)
		file_ecrire(base);
	annoncer_file();
}

/* Rend NULL si la commande est faite, sinon la raison du refus. */
static const char *commande(struct client *c, char *ligne)
{
	char *arg = strchr(ligne, ' ');
	if (arg) {
		*arg++ = 0;
		while (*arg == ' ')
			arg++;
	} else {
		arg = ligne + strlen(ligne);
	}

	if (!strcmp(ligne, "jouer")) {
		/* jouer ORIGINE [RANG] ; RANG -1 : départ tiré au hasard */
		char origine[96];
		int rang = 0;
		struct entree *e;
		if (sscanf(arg, "%95s %d", origine, &rang) < 1)
			return "origine attendue";
		int n = file_origine(base, origine, &e);
		if (n < 0)
			return "origine inconnue";
		if (!n)
			return "rien à jouer";
		file_remplacer(e, n, rang, origine);
		file_enregistrer();
		lec_jouer();
	} else if (!strcmp(ligne, "fichier") || !strcmp(ligne, "fichier+")) {
		/* un fichier désigné par son chemin, dans la bibliothèque ou non */
		struct entree *e;
		if (file_chemin(base, arg, &e) < 0)
			return "chemin absolu attendu";
		if (ligne[7]) {
			bool vide = !file.n;
			file_ajouter(e, 1, false);
			if (vide)
				file.courant = file.n ? 0 : -1;
			file_enregistrer();
			lec_file_changee();
		} else {
			file_remplacer(e, 1, 0, "fichier");
			file_enregistrer();
			lec_jouer();
		}
	} else if (!strcmp(ligne, "ajouter") || !strcmp(ligne, "ensuite")) {
		struct entree *e;
		bool vide = !file.n;
		int n = file_origine(base, arg, &e);
		if (n < 0)
			return "origine inconnue";
		if (!n)
			return "rien à ajouter";
		if (file.n + n > MU_FILE_MAX) {
			file_liberer_entrees(e, n);
			return "file pleine";
		}
		file_ajouter(e, n, ligne[0] == 'e');
		if (vide)
			file.courant = file.n ? 0 : -1;
		file_enregistrer();
		lec_file_changee();
	} else if (!strcmp(ligne, "aller")) {
		if (!*arg || !file_aller_rang(atoi(arg)))
			return "rang hors de la file";
		lec_jouer();
	} else if (!strcmp(ligne, "retirer")) {
		bool jouait = lec.etat == ET_LECTURE || lec.etat == ET_CHARGEMENT;
		int r = *arg ? file_retirer(atoi(arg)) : -1;
		if (r < 0)
			return "rang hors de la file";
		file_enregistrer();
		if (r == 1) {
			/* le morceau courant est parti : le suivant prend sa place */
			if (file.n && jouait) {
				lec_jouer();
			} else {
				lec_arret();
				annoncer_morceau();
			}
		} else {
			lec_file_changee();
		}
	} else if (!strcmp(ligne, "deplacer")) {
		int de, vers;
		if (sscanf(arg, "%d %d", &de, &vers) != 2 || file_deplacer(de, vers) < 0)
			return "rangs hors de la file";
		file_enregistrer();
		lec_file_changee();
		annoncer_etat();
	} else if (!strcmp(ligne, "vider")) {
		lec_arret();
		file_vider();
		file_enregistrer();
		annoncer_morceau();
		annoncer_etat();
		lec_sauver();
	} else if (!strcmp(ligne, "pause")) {
		lec_pause(true);
	} else if (!strcmp(ligne, "reprendre")) {
		lec_reprendre();
	} else if (!strcmp(ligne, "bascule")) {
		lec_bascule();
	} else if (!strcmp(ligne, "arret")) {
		lec_arret();
	} else if (!strcmp(ligne, "suivant")) {
		lec_suivant();
	} else if (!strcmp(ligne, "precedent")) {
		lec_precedent();
	} else if (!strcmp(ligne, "position")) {
		if (!*arg)
			return "millisecondes attendues";
		lec_aller(atoll(arg), false);
	} else if (!strcmp(ligne, "saut")) {
		if (!*arg)
			return "millisecondes attendues";
		lec_aller(atoll(arg), true);
	} else if (!strcmp(ligne, "vitesse")) {
		int v = atoi(arg);
		if (v != 1 && v != 2 && v != 4 && v != -2 && v != -4)
			return "vitesse 1, 2, 4, -2 ou -4";
		lec_vitesse(v);
	} else if (!strcmp(ligne, "aleatoire")) {
		if (strcmp(arg, "0") && strcmp(arg, "1"))
			return "0 ou 1";
		lec_aleatoire(arg[0] == '1');
	} else if (!strcmp(ligne, "repetition")) {
		int r = -1;
		for (int i = 0; i < 3; i++)
			if (!strcmp(arg, noms_repetition[i]))
				r = i;
		if (r < 0)
			return "non, tout ou un";
		lec_repetition((enum repetition)r);
	} else if (!strcmp(ligne, "volume")) {
		if (!*arg)
			return "0 à 100";
		lec_volume(atof(arg));
	} else if (!strcmp(ligne, "etat")) {
		char l[320];
		ligne_etat(l, sizeof(l));
		envoyer(c, l);
		ligne_file(l, sizeof(l));
		envoyer(c, l);
	} else if (!strcmp(ligne, "quitter")) {
		sortir = 1;
	} else {
		return "commande inconnue";
	}
	return NULL;
}

static void ligne_recue(struct client *c, char *ligne)
{
	char reponse[200];
	const char *refus;
	if (!*ligne)
		return;
	refus = commande(c, ligne);
	if (refus)
		snprintf(reponse, sizeof(reponse), "refus %s", refus);
	else
		snprintf(reponse, sizeof(reponse), "ok");
	envoyer(c, reponse);
}

static void client_parti(int i)
{
	close(clients[i].fd);
	memmove(&clients[i], &clients[i + 1], (size_t)(nb_clients - i - 1) * sizeof(clients[0]));
	nb_clients--;
	/* Le doigt qui tenait l'avance rapide a peut-être disparu avec lui. */
	if (lec.vitesse != 1)
		lec_vitesse(1);
	lec_repos();
}

static void client_lisible(int i)
{
	struct client *c = &clients[i];
	ssize_t r = recv(c->fd, c->tampon + c->n, sizeof(c->tampon) - 1 - c->n, MSG_DONTWAIT);
	if (r == 0 || (r < 0 && errno != EAGAIN && errno != EINTR)) {
		client_parti(i);
		return;
	}
	if (r < 0)
		return;
	c->n += (size_t)r;
	c->tampon[c->n] = 0;
	char *s = c->tampon, *fin;
	while ((fin = strchr(s, '\n'))) {
		*fin = 0;
		ligne_recue(c, s);
		s = fin + 1;
	}
	c->n = strlen(s);
	memmove(c->tampon, s, c->n + 1);
	if (c->n == sizeof(c->tampon) - 1)
		c->n = 0;	/* ligne démesurée : jetée */
}

/* ------------------------------------------------------------------ balayage */

static void progres(const char *ligne)
{
	puts(ligne);
	fflush(stdout);
}

/* Ouvre la base de Musique ; base_lecture_seule si elle vient d'un programme plus récent. */
static bool ouvrir_base(void)
{
	enum zc_base_etat e = zc_base_ouvrir(&mu_base, &base);
	base_lecture_seule = e == ZC_BASE_PLUS_RECENTE;
	return e != ZC_BASE_ECHEC;
}

int zmusiqued_balayage(void)
{
	char verrou[PATH_MAX];
	struct mu_bilan b;
	if (!zc_chemin_donnees(verrou, sizeof(verrou), MU_APPLI, "balayage.verrou"))
		return 2;
	int v = open(verrou, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
	if (v < 0 || flock(v, LOCK_EX | LOCK_NB)) {
		puts("occupe");
		return 3;
	}
	if (!ouvrir_base())
		return 2;
	if (base_lecture_seule) {
		puts("refus base plus récente que ce programme");
		zc_base_fermer(base);
		return 4;
	}
	int r = mu_balayer(base, &b, progres);
	printf("fin vus=%d lus=%d inchanges=%d retires=%d erreurs=%d dossiers=%d\n", b.vus, b.lus,
	       b.inchanges, b.retires, b.erreurs, b.dossiers);
	zc_base_fermer(base);
	return r < 0 ? 2 : 0;
}

/* -------------------------------------------------------------------- serveur */

static void signal_fin(int s)
{
	(void)s;
	sortir = 1;
}

int zmusiqued_serveur(void)
{
	const char *dossier = mu_dossier_execution();
	char chemin_socket[300], chemin_verrou[300];
	if (!dossier) {
		fprintf(stderr, "zmusiqued : XDG_RUNTIME_DIR n'est pas posé\n");
		return 2;
	}
	snprintf(chemin_socket, sizeof(chemin_socket), "%s/moteur.sock", dossier);
	snprintf(chemin_verrou, sizeof(chemin_verrou), "%s/moteur.verrou", dossier);
	int verrou = open(chemin_verrou, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
	if (verrou < 0 || flock(verrou, LOCK_EX | LOCK_NB))
		return 3;	/* un démon tourne déjà */

	signal(SIGPIPE, SIG_IGN);
	signal(SIGTERM, signal_fin);
	signal(SIGINT, signal_fin);

	if (!ouvrir_base())
		return 2;
	int fd_moteur = mo_init();
	if (fd_moteur < 0)
		return 2;

	struct sockaddr_un adresse = { .sun_family = AF_UNIX };
	if (strlen(chemin_socket) >= sizeof(adresse.sun_path)) {
		fprintf(stderr, "zmusiqued : chemin du socket trop long\n");
		return 2;
	}
	strcpy(adresse.sun_path, chemin_socket);
	int ecoute = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	unlink(chemin_socket);
	mode_t ancien = umask(077);
	if (ecoute < 0 || bind(ecoute, (struct sockaddr *)&adresse, sizeof(adresse)) || listen(ecoute, 8)) {
		perror("zmusiqued : socket");
		return 2;
	}
	umask(ancien);

	lec_init();
	int fd_bus = mpris_ouvrir();
	int fd_appel = appel_init();	/* la pause à l'appel (appel.c) */

	while (!sortir) {
		/* Avant d'attendre : sd-bus peut tenir des messages déjà lus sur son socket. */
		mpris_traiter();
		struct pollfd p[4 + MAX_CLIENTS];
		int np = 0;
		p[np++] = (struct pollfd){ ecoute, POLLIN, 0 };
		p[np++] = (struct pollfd){ fd_moteur, POLLIN, 0 };
		p[np++] = (struct pollfd){ fd_bus, fd_bus >= 0 ? (short)mpris_evenements() : 0, 0 };
		p[np++] = (struct pollfd){ fd_appel, fd_appel >= 0 ? POLLIN : 0, 0 };
		int premier_client = np, n_avant = nb_clients;
		for (int i = 0; i < nb_clients; i++)
			p[np++] = (struct pollfd){ clients[i].fd, POLLIN, 0 };

		if (poll(p, (nfds_t)np, lec_delai_ms()) < 0 && errno != EINTR)
			break;
		if (!lec_echeances())
			break;
		if (p[1].revents)
			lec_moteur();
		if (p[3].revents)
			appel_lisible();
		/* du dernier au premier : un client qui part décale ceux d'après */
		for (int i = n_avant - 1; i >= 0; i--)
			if (p[premier_client + i].revents)
				client_lisible(i);
		if (p[0].revents & POLLIN) {
			int fd = accept4(ecoute, NULL, NULL, SOCK_CLOEXEC);
			if (fd >= 0 && nb_clients < MAX_CLIENTS) {
				char l[320];
				struct client *c = &clients[nb_clients++];
				c->fd = fd;
				c->n = 0;
				ligne_etat(l, sizeof(l));
				envoyer(c, l);
				ligne_file(l, sizeof(l));
				envoyer(c, l);
			} else if (fd >= 0) {
				close(fd);
			}
		}
	}

	lec_fin();
	appel_fin();
	mpris_fermer();
	unlink(chemin_socket);
	zc_base_fermer(base);
	return 0;
}
