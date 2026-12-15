// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : le lien avec le démon de lecture zmusiqued, par son
 * socket ($XDG_RUNTIME_DIR/ztmusique/moteur.sock, ../zmusiqued/PROTOCOLE.md).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * L'interface se joint au démon s'il tourne déjà ; elle ne le lance qu'à la
 * première commande (parcourir la bibliothèque ne lance rien). Le démon dit
 * l'état à chaque changement, jamais à intervalle : la position se calcule
 * de « pos » et de l'instant « a ».
 */
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include "musique.h"

struct m_lecture m_lec = { .rang = -1, .vitesse = 1, .volume = 100 };

static int fd = -1;
static char tampon[16384];
static size_t n_tampon;
static int64_t morceau_lu = -2, version_lue = -1;
static int rang_lu = -2;

static void lisible(int f, void *donnee);

static bool joindre(void)
{
	const char *chemin = mu_chemin_socket();
	struct sockaddr_un a = { .sun_family = AF_UNIX };
	if (fd >= 0)
		return true;
	if (!chemin || strlen(chemin) >= sizeof(a.sun_path))
		return false;
	strcpy(a.sun_path, chemin);
	int s = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
	if (s < 0)
		return false;
	if (connect(s, (struct sockaddr *)&a, sizeof(a)) < 0) {
		close(s);
		return false;
	}
	fd = s;
	n_tampon = 0;
	m_lec.joint = true;
	zmc_watch_fd(fd, lisible, NULL);
	return true;
}

static void perdu(void)
{
	if (fd >= 0) {
		zmc_watch_fd(fd, NULL, NULL);
		close(fd);
	}
	fd = -1;
	m_lec.joint = false;
	/* le démon est sorti (rien à jouer) : ce qu'il a laissé dans la base reste vrai */
	if (m_lec.etat != E_ARRET) {
		m_lec.etat = m_lec.etat == E_LECTURE || m_lec.etat == E_CHARGEMENT ? E_PAUSE : m_lec.etat;
		m_tics();
		zmc_redraw();
	}
}

void m_lien_init(void)
{
	if (!m_rendu)
		joindre();
}

bool m_commande(const char *format, ...)
{
	char ligne[1400];
	va_list ap;
	if (m_rendu)
		return false;
	va_start(ap, format);
	int n = vsnprintf(ligne, sizeof(ligne) - 1, format, ap);
	va_end(ap);
	if (n < 0 || n >= (int)sizeof(ligne) - 1)
		return false;
	ligne[n++] = '\n';
	if (!joindre()) {
		/* pas de démon : on le lance, puis on attend son socket (au plus 1 s, une fois) */
		const char *const argv[] = { "zmusiqued", NULL };
		if (!zc_lancer(argv)) {
			snprintf(m_lec.erreur, sizeof(m_lec.erreur), "%s", ZT_("the player did not start"));
			return false;
		}
		for (int i = 0; i < 50 && !joindre(); i++)
			nanosleep(&(struct timespec){ 0, 20000000 }, NULL);
		if (fd < 0) {
			snprintf(m_lec.erreur, sizeof(m_lec.erreur), "%s", ZT_("the player did not start"));
			return false;
		}
	}
	if (send(fd, ligne, (size_t)n, MSG_NOSIGNAL) != n) {
		perdu();
		return false;
	}
	return true;
}

int64_t m_position(void)
{
	int64_t p = m_lec.pos;
	if (m_lec.etat == E_LECTURE && m_lec.vitesse > 0) {
		struct timespec t;
		clock_gettime(CLOCK_MONOTONIC, &t);
		int64_t maintenant = (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
		p += (maintenant - m_lec.a) * m_lec.vitesse;
	}
	if (m_lec.duree > 0 && p > m_lec.duree)
		p = m_lec.duree;
	return p < 0 ? 0 : p;
}

bool m_joue(void)
{
	return m_lec.etat == E_LECTURE || m_lec.etat == E_CHARGEMENT;
}

bool m_a_un_morceau(void)
{
	return m_lec.rang >= 0 && m_lec.n > 0;
}

/* La fiche du morceau courant : dans la base, ou dans la file pour un fichier hors bibliothèque. */
void m_lec_fiche(void)
{
	sqlite3_stmt *s = NULL;
	m_lec.titre[0] = m_lec.artiste[0] = m_lec.album[0] = m_lec.pochette[0] = 0;
	m_lec.album_id = 0;
	if (!m_base || m_lec.rang < 0)
		return;
	if (m_lec.morceau > 0) {
		if (sqlite3_prepare_v2(m_base, "SELECT m.titre, ar.nom, coalesce(al.titre, ''), coalesce(al.pochette, ''),"
					       " coalesce(al.id, 0) FROM morceau m JOIN artiste ar ON ar.id = m.artiste_id"
					       " LEFT JOIN album al ON al.id = m.album_id WHERE m.id = ?",
				       -1, &s, NULL) == SQLITE_OK) {
			sqlite3_bind_int64(s, 1, m_lec.morceau);
			if (sqlite3_step(s) == SQLITE_ROW) {
				const char *p = (const char *)sqlite3_column_text(s, 3), *d = mu_dossier_pochettes();
				snprintf(m_lec.titre, sizeof(m_lec.titre), "%s", (const char *)sqlite3_column_text(s, 0));
				snprintf(m_lec.artiste, sizeof(m_lec.artiste), "%s", (const char *)sqlite3_column_text(s, 1));
				snprintf(m_lec.album, sizeof(m_lec.album), "%s", (const char *)sqlite3_column_text(s, 2));
				if (p && p[0] && d)
					snprintf(m_lec.pochette, sizeof(m_lec.pochette), "%s/%s", d, p);
				m_lec.album_id = sqlite3_column_int64(s, 4);
			}
		}
	} else if (sqlite3_prepare_v2(m_base, "SELECT coalesce(titre, chemin) FROM file WHERE rang = ?",
				      -1, &s, NULL) == SQLITE_OK) {
		sqlite3_bind_int(s, 1, m_lec.rang);
		if (sqlite3_step(s) == SQLITE_ROW)
			snprintf(m_lec.titre, sizeof(m_lec.titre), "%s", (const char *)sqlite3_column_text(s, 0));
	}
	sqlite3_finalize(s);
}

static const char *const etats[] = { "arret", "chargement", "lecture", "pause" };
static const char *const repetitions[] = { "non", "tout", "un" };

/* « etat lecture rang=2 morceau=42 pos=12400 a=… » : les champs connus, les autres ignorés. */
static void lire_etat(const char *ligne)
{
	char mot[24];
	const char *p = ligne + 5;
	if (sscanf(p, "%23s", mot) != 1)
		return;
	for (int i = 0; i < 4; i++)
		if (!strcmp(mot, etats[i]))
			m_lec.etat = (enum m_etat)i;
	for (p = strchr(p, ' '); p; p = strchr(p + 1, ' ')) {
		char cle[16], valeur[24];
		if (sscanf(p + 1, "%15[^=]=%23s", cle, valeur) != 2)
			continue;
		long long v = strtoll(valeur, NULL, 10);
		if (!strcmp(cle, "rang")) m_lec.rang = (int)v;
		else if (!strcmp(cle, "morceau")) m_lec.morceau = v;
		else if (!strcmp(cle, "pos")) m_lec.pos = v;
		else if (!strcmp(cle, "a")) m_lec.a = v;
		else if (!strcmp(cle, "duree")) m_lec.duree = v;
		else if (!strcmp(cle, "alea")) m_lec.alea = v != 0;
		else if (!strcmp(cle, "vitesse")) m_lec.vitesse = (int)v;
		else if (!strcmp(cle, "volume")) m_lec.volume = (int)v;
		else if (!strcmp(cle, "file")) m_lec.version_file = v;
		else if (!strcmp(cle, "n")) m_lec.n = (int)v;
		else if (!strcmp(cle, "rep"))
			for (int i = 0; i < 3; i++)
				if (!strcmp(valeur, repetitions[i]))
					m_lec.repetition = i;
	}
}

void m_lien_ligne(const char *ligne)
{
	if (!strncmp(ligne, "etat ", 5)) {
		enum m_etat avant = m_lec.etat;
		int alea = m_lec.alea, rep = m_lec.repetition;
		lire_etat(ligne);
		bool autre = m_lec.morceau != morceau_lu || m_lec.rang != rang_lu || m_lec.version_file != version_lue;
		if (autre) {
			morceau_lu = m_lec.morceau;
			rang_lu = m_lec.rang;
			version_lue = m_lec.version_file;
			m_lec_fiche();
			m_lec.erreur[0] = 0;
		}
		m_tics();
		if (m_rendu)
			return;
		/* le pied (mini-lecteur) et le lecteur se redessinent pour un changement qui se voit ;
		 * la position seule passe par la surcouche */
		if (autre || avant != m_lec.etat || alea != m_lec.alea || rep != m_lec.repetition) {
			if (autre && zmc.page == P_FILE)
				m_detail_file();
			zmc_redraw();
		} else {
			zmc_present();
		}
	} else if (!strncmp(ligne, "file ", 5)) {
		if (zmc.page == P_FILE && !m_rendu) {
			m_detail_file();
			zmc_redraw();
		}
	} else if (!strncmp(ligne, "erreur ", 7)) {
		const char *tab = strchr(ligne, '\t');
		size_t n = tab ? (size_t)(tab - ligne - 7) : strlen(ligne + 7);
		snprintf(m_lec.erreur, sizeof(m_lec.erreur), "%.*s", (int)(n < 190 ? n : 190), ligne + 7);
		if (zmc.page == P_LECTEUR && !m_rendu)
			zmc_redraw();
	} else if (!strncmp(ligne, "refus ", 6)) {
		fprintf(stderr, "ztmusique : le démon refuse : %s\n", ligne + 6);
	}
}

static void lisible(int f, void *donnee)
{
	(void)donnee;
	for (;;) {
		ssize_t r = recv(f, tampon + n_tampon, sizeof(tampon) - 1 - n_tampon, MSG_DONTWAIT);
		if (r == 0 || (r < 0 && errno != EAGAIN && errno != EINTR)) {
			perdu();
			return;
		}
		if (r < 0)
			return;
		n_tampon += (size_t)r;
		tampon[n_tampon] = 0;
		char *debut = tampon, *fin;
		while ((fin = strchr(debut, '\n'))) {
			*fin = 0;
			m_lien_ligne(debut);
			debut = fin + 1;
		}
		n_tampon = strlen(debut);
		memmove(tampon, debut, n_tampon + 1);
		if (n_tampon == sizeof(tampon) - 1)
			n_tampon = 0;
	}
}
