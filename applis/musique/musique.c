// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : l'appli ztmusique elle-même : cycle de vie, renvoi
 * des pages et des actions, menus « … », balayage, fichiers ouverts depuis
 * une autre appli.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "musique.h"

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

bool m_rendu;
char m_saisie[128];
int m_champ;
char m_a_ajouter[1100];
int m_retour = P_LISTES;
bool m_balayage_en_cours;
struct m_menu m_menu;
double m_l = 360;

void m_init(void)
{
	static bool fait;
	if (fait)
		return;
	fait = true;
	zc_init(MU_APPLI);	/* le dossier de données est celui de la base : ~/.local/share/ztos/musique */
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
}

/* ---- aller d'une page à l'autre ---- */

void m_aller(int page)
{
	if (page == zmc.page)
		return;
	if (page == P_FILE)
		m_detail_file();
	if (page == P_RECHERCHE)
		m_detail_recherche(m_saisie);
	if (m_champ && page != P_RECHERCHE && page != P_NOUVELLE_LISTE) {
		m_champ = 0;
		zmc_keyboard(false);
	}
	zmc_go(page, page > zmc.page ? 1 : -1);
}

void m_nouvelle_liste(const char *a_ajouter)
{
	snprintf(m_a_ajouter, sizeof(m_a_ajouter), "%s", a_ajouter ? a_ajouter : "");
	m_retour = zmc.page;
	m_saisie[0] = 0;
	m_champ = A_NOM_CHAMP;
	zmc_keyboard(true);
	zmc_go(P_NOUVELLE_LISTE, 1);
}

/* ---- les menus « … » d'une ligne tenue ---- */

enum { Q_ENSUITE, Q_AJOUTER, Q_LISTES, Q_FAVORI, Q_RETIRER_LISTE, Q_RETIRER_FILE, Q_MONTER, Q_DESCENDRE,
       Q_NOUVELLE, Q_LISTE /* + rang dans m_biblio.listes */ };

static void ligne(const char *texte, int quoi)
{
	if (m_menu.n >= M_MENU_LIGNES)
		return;
	m_menu.lignes[m_menu.n] = texte;
	m_menu.quoi[m_menu.n++] = quoi;
}

static void ouvrir(void)
{
	m_menu.ouvert = true;
	zmc_list_freeze(true);	/* la page ne défile plus sous le menu */
	zmc_haptic("tap");
	zmc_redraw();
}

void m_menu_ouvrir_morceau(const char *origine, const char *chemin, int64_t liste, int rang)
{
	memset(&m_menu, 0, sizeof(m_menu));
	snprintf(m_menu.origine, sizeof(m_menu.origine), "%s", origine);
	snprintf(m_menu.chemin, sizeof(m_menu.chemin), "%s", chemin ? chemin : "");
	snprintf(m_menu.pour_liste, sizeof(m_menu.pour_liste), "chemin:%s", m_menu.chemin);
	m_menu.liste = liste;
	m_menu.rang = rang;
	ligne("play next", Q_ENSUITE);
	ligne("add to queue", Q_AJOUTER);
	ligne("add to a playlist", Q_LISTES);
	ligne(m_favori(m_menu.chemin) ? "remove from favourites" : "add to favourites", Q_FAVORI);
	if (liste)
		ligne("remove from this playlist", Q_RETIRER_LISTE);
	ouvrir();
}

void m_menu_ouvrir_album(int64_t album)
{
	memset(&m_menu, 0, sizeof(m_menu));
	snprintf(m_menu.origine, sizeof(m_menu.origine), "album:%lld", (long long)album);
	snprintf(m_menu.pour_liste, sizeof(m_menu.pour_liste), "album:%lld", (long long)album);
	ligne("play next", Q_ENSUITE);
	ligne("add to queue", Q_AJOUTER);
	ligne("add to a playlist", Q_LISTES);
	ouvrir();
}

void m_menu_ouvrir_file(int rang)
{
	memset(&m_menu, 0, sizeof(m_menu));
	m_menu.rang = rang;
	if (rang >= 0 && rang < m_detail.n) {
		snprintf(m_menu.chemin, sizeof(m_menu.chemin), "%s", m_detail.morceaux[rang].chemin);
		snprintf(m_menu.pour_liste, sizeof(m_menu.pour_liste), "chemin:%s", m_menu.chemin);
	}
	ligne("remove from the queue", Q_RETIRER_FILE);
	if (rang > 0)
		ligne("move up", Q_MONTER);
	if (rang + 1 < m_detail.n)
		ligne("move down", Q_DESCENDRE);
	ligne("add to a playlist", Q_LISTES);
	ouvrir();
}

/* Le second menu : les listes de l'utilisateur, et une nouvelle. */
static void menu_listes(void)
{
	m_menu.n = 0;
	for (int i = 3; i < m_biblio.n_listes && m_menu.n < M_MENU_LIGNES - 1; i++)
		ligne(m_biblio.listes[i].nom, Q_LISTE + i);
	ligne("new playlist", Q_NOUVELLE);
	zmc_redraw();
}

void m_menu_fermer(void)
{
	if (!m_menu.ouvert)
		return;
	m_menu.ouvert = false;
	zmc_list_freeze(false);
	zmc_redraw();
}

void m_menu_choisir(int i)
{
	if (i < 0 || i >= m_menu.n)
		return;
	int q = m_menu.quoi[i];
	if (q == Q_LISTES) {
		menu_listes();	/* le menu reste ouvert, avec les listes */
		return;
	}
	m_menu_fermer();
	switch (q) {
	case Q_ENSUITE:
		m_commande("ensuite %s", m_menu.origine);
		break;
	case Q_AJOUTER:
		m_commande("ajouter %s", m_menu.origine);
		break;
	case Q_FAVORI:
		m_favori_basculer(m_menu.chemin);
		m_biblio_charger();
		break;
	case Q_RETIRER_LISTE:
		m_liste_retirer(m_menu.liste, m_menu.rang);
		for (int k = 3; k < m_biblio.n_listes; k++)
			if (m_biblio.listes[k].id == m_menu.liste)
				m_detail_liste(&m_biblio.listes[k]);
		m_biblio_charger();
		break;
	case Q_RETIRER_FILE:
		m_commande("retirer %d", m_menu.rang);
		break;
	case Q_MONTER:
		m_commande("deplacer %d %d", m_menu.rang, m_menu.rang - 1);
		break;
	case Q_DESCENDRE:
		m_commande("deplacer %d %d", m_menu.rang, m_menu.rang + 1);
		break;
	case Q_NOUVELLE:
		m_nouvelle_liste(m_menu.pour_liste);
		break;
	default:
		if (q >= Q_LISTE && q - Q_LISTE < m_biblio.n_listes) {
			m_liste_ajouter(m_biblio.listes[q - Q_LISTE].id, m_menu.pour_liste);
			m_biblio_charger();
			zmc_haptic("tap");
		}
		break;
	}
}

void m_menu_dessiner(cairo_t *cr)
{
	struct zc_menu m = {
		.lignes = m_menu.lignes, .n_lignes = m_menu.n,
		.action_ligne = A_MENU_LIGNE, .action_fermer = A_MENU_FERMER,
	};
	zc_menu(cr, &m);
}

/* ---- le balayage : zmusiqued --balayage, sa sortie suivie ---- */

static int balayage_fd = -1;
static pid_t balayage_pid;

static void balayage_lisible(int fd, void *donnee)
{
	char b[4096];
	(void)donnee;
	ssize_t r = read(fd, b, sizeof(b));
	if (r > 0)
		return;		/* une ligne par dossier : rien à en montrer de plus que les points */
	if (r < 0 && (errno == EAGAIN || errno == EINTR))
		return;
	zmc_watch_fd(fd, NULL, NULL);
	close(fd);
	balayage_fd = -1;
	if (balayage_pid > 0)
		waitpid(balayage_pid, NULL, 0);
	balayage_pid = 0;
	m_balayage_en_cours = false;
	zmc_busy(false);
	m_biblio_charger();
	if (zmc.page == P_REGLAGES)
		zmc_redraw();
}

void m_balayer(void)
{
	int tube[2];
	if (m_rendu || balayage_fd >= 0 || pipe2(tube, O_CLOEXEC) < 0)
		return;
	pid_t p = fork();
	if (p < 0) {
		close(tube[0]);
		close(tube[1]);
		return;
	}
	if (p == 0) {
		int nul = open("/dev/null", O_RDWR | O_CLOEXEC);
		dup2(tube[1], 1);
		if (nul >= 0) {
			dup2(nul, 0);
			dup2(nul, 2);
		}
		execlp("zmusiqued", "zmusiqued", "--balayage", (char *)NULL);
		_exit(127);
	}
	close(tube[1]);
	fcntl(tube[0], F_SETFL, O_NONBLOCK);
	balayage_fd = tube[0];
	balayage_pid = p;
	m_balayage_en_cours = true;
	zmc_busy(true);
	zmc_watch_fd(balayage_fd, balayage_lisible, NULL);
	if (zmc.page == P_REGLAGES || !m_biblio.n_morceaux)
		zmc_redraw();
}

/* ---- des fichiers donnés par une autre appli (Fichiers, xdg-open) ---- */

void m_ouvrir_fichiers(int n, char **chemins)
{
	bool premier = true;
	for (int i = 0; i < n; i++) {
		char vrai[4096];
		/* Exec=ztmusique %F : des chemins de fichiers, jamais des adresses */
		if (!strncmp(chemins[i], "file://", 7) || !realpath(chemins[i], vrai))
			continue;
		zc_recent_noter(vrai);
		if (m_commande("%s %s", premier ? "fichier" : "fichier+", vrai))
			premier = false;
	}
}

/* ---- l'appli ---- */

static double render(cairo_t *cr, int page)
{
	double h = 0;
	/* Grand écran : une page de bibliothèque se dessine à la largeur de sa
	 * colonne ; ses rangées, dessinées plus tard par le fil du cœur, lisent
	 * m_l. Le volet du lecteur est collé par la surcouche (dans un rendu :
	 * dessiné ici, après la page). */
	bool deux = m_deux_volets(page);
	double l = deux ? m_largeur_gauche() : zmc.width;
	if (l != m_l) {
		m_l = l;
		m_revision++;	/* des rangées d'une autre largeur */
	}
	int largeur = zmc.width;
	if (deux)
		zmc.width = (int)l;
	switch (page) {
	case P_ALBUMS: h = m_page_albums(cr); break;
	case P_ARTISTES: h = m_page_artistes(cr); break;
	case P_MORCEAUX: h = m_page_morceaux(cr); break;
	case P_LISTES: h = m_page_listes(cr); break;
	case P_ALBUM: h = m_page_album(cr); break;
	case P_ARTISTE: h = m_page_artiste(cr); break;
	case P_LISTE: h = m_page_liste(cr); break;
	case P_LECTEUR: h = m_page_lecteur(cr); break;
	case P_FILE: h = m_page_file(cr); break;
	case P_RECHERCHE: h = m_page_recherche(cr); break;
	case P_REGLAGES: h = m_page_reglages(cr); break;
	case P_NOUVELLE_LISTE: h = m_page_nouvelle_liste(cr); break;
	default: break;
	}
	zmc.width = largeur;
	if (deux && m_rendu)
		m_volet_dans_page(cr);
	if (m_menu.ouvert && page == zmc.page)
		m_menu_dessiner(cr);
	return h;
}

static void activate(int action, int arg)
{
	if (action == A_MENU_LIGNE) {
		m_menu_choisir(arg);
		return;
	}
	if (action == A_MENU_FERMER) {
		m_menu_fermer();
		return;
	}
	if (action == A_BARRE || action == A_MINI || action == A_MINI_BASCULE || (action >= A_LECT_BASCULE && action <= A_FILE_VIDER))
		m_action_lecture(action, arg);
	else if (action >= A_RECH_CHAMP && action <= A_REG_DOSSIER_RETIRER)
		m_action_autres(action, arg);
	else
		m_action_biblio(action, arg);
	m_tics();
}

static bool hold(int action, int arg)
{
	if (m_menu.ouvert)
		return false;
	return m_tenir_biblio(action, arg) || m_tenir_lecture(action, arg);
}

static bool back(void)
{
	if (m_menu.ouvert) {
		m_menu_fermer();
		return true;
	}
	if (m_champ) {
		m_champ = 0;
		zmc_keyboard(false);
	}
	switch (zmc.page) {
	case P_ALBUM:
	case P_ARTISTE:
		zmc_go(P_ALBUMS + (zmc.page == P_ARTISTE), -1);
		return true;
	case P_LISTE:
		zmc_go(P_LISTES, -1);
		return true;
	case P_NOUVELLE_LISTE:
		zmc_go(m_retour, -1);
		return true;
	case P_FILE:
		zmc_go(P_LECTEUR, -1);
		return true;
	case P_LECTEUR:
	case P_RECHERCHE:
	case P_REGLAGES:
		zmc_go(P_ALBUMS, -1);
		return true;
	default:
		return false;	/* sur la bibliothèque : on ferme ; la musique continue */
	}
}

static void arrived(int page)
{
	if (page <= P_LISTES)
		zmc_pivot_changed();	/* quatre onglets en rond */
	if (page == P_LECTEUR)
		m_lec_fiche();
	m_tics();
	zmc_present();
}

static void overlay(int page)
{
	m_tics();	/* une image dessinée : l'appli est devant, la seconde reprend s'il le faut */
	if (!m_menu.ouvert)
		m_surcouche_lecteur();	/* le lecteur, ou le volet sur un grand écran */
}

static bool touch(int phase, int id, double x, double y, uint32_t time)
{
	(void)id;
	(void)time;
	return m_toucher_lecteur(phase, x, y);
}

static bool pinch(int phase, double rapport, double cx, double cy)
{
	(void)cx;
	(void)cy;
	return m_pincer_albums(phase, rapport);
}

static void resized(void)
{
	m_revision++;
}

const struct zmc_app m_appli = {
	.app_id = "ztmusique", .title = "Music", .caps = "MUSIC",
	.render = render, .activate = activate, .back = back, .hold = hold, .text = m_taper,
	.arrived = arrived, .overlay = overlay, .touch = touch, .pinch = pinch,
	.footer = m_pied, .resized = resized, .safe_area = true,
};
