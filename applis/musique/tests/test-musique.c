// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique/tests : l'interface ztmusique sans écran ni démon.
 * Chaque page rendue en PNG avec les données d'exemple (360 points, et 600
 * pour la tablette) ; l'appui long ; les lignes du démon ; la position
 * calculée sans tic ; le pied fixe ; la langue.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "musique.h"

int m_page_par_nom(const char *nom);

static int ko;

static void verifie(bool vrai, const char *quoi)
{
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static bool rendu(int page, const char *nom, int largeur_px)
{
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	zmc.page = page;
	m_exemple();
	if (zmc_render_png(&m_appli, page, 760, chemin) != 0)
		return false;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) == largeur_px &&
		   cairo_image_surface_get_height(s) > 0;
	cairo_surface_destroy(s);
	return bon;
}

static int64_t maintenant(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

int main(void)
{
	char quoi[160];
	m_init();
	m_rendu = true;

	verifie(!strcmp(zc_appli(), "musique"), "zc_init : les données de l'appli sont celles de la base (musique)");
	verifie(!strcmp(ZT_("playing"), "en cours"), "une phrase de l'appli est traduite");
	verifie(!strcmp(ZT_("add to a playlist"), "ajouter à une liste"), "une phrase du menu est traduite");

	/* ---- toutes les pages, au téléphone ---- */
	static const char *const pages[] = { "albums", "artistes", "morceaux", "listes", "album", "artiste", "liste",
					     "lecteur", "file", "recherche", "reglages", "nouvelle-liste" };
	for (size_t i = 0; i < sizeof(pages) / sizeof(pages[0]); i++) {
		char png[64];
		int p = m_page_par_nom(pages[i]);
		snprintf(png, sizeof(png), "musique-%s.png", pages[i]);
		snprintf(quoi, sizeof(quoi), "page %s rendue (360 points, 1440 px)", pages[i]);
		verifie(p >= 0 && rendu(p, png, 1440), quoi);
	}
	/* le menu « … » d'un morceau tenu, par-dessus la liste */
	zmc.page = P_MORCEAUX;
	m_exemple();
	m_menu_ouvrir_morceau("morceaux:3", "/exemple.flac", 0, 2);
	verifie(m_menu.ouvert && m_menu.n == 4, "menu d'un morceau : lire ensuite, file, liste, favori");
	{
		char c[1024];
		const char *s = getenv("ZC_TEST_SORTIE");
		snprintf(c, sizeof(c), "%s/musique-menu.png", s ? s : ".");
		verifie(zmc_render_png(&m_appli, P_MORCEAUX, 760, c) == 0, "menu « … » rendu sur la page des morceaux");
	}
	m_menu.ouvert = false;
	zmc.page = P_FILE;
	m_exemple();		/* une file de douze morceaux */
	m_menu_ouvrir_file(0);
	verifie(m_menu.n == 3 && !strcmp(m_menu.lignes[0], "remove from the queue"),
		"menu de la file, premier morceau : retirer, descendre, liste (pas « monter »)");
	m_menu.ouvert = false;

	/* ---- la tablette : 600 points ---- */
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	verifie(rendu(P_ALBUMS, "musique-albums-600.png", 2400), "albums à 600 points (tablette) : la grille suit la largeur");
	verifie(rendu(P_LECTEUR, "musique-lecteur-600.png", 2400), "lecteur à 600 points");
	verifie(rendu(P_FILE, "musique-file-600.png", 2400), "file d'attente à 600 points");
	verifie(rendu(P_MORCEAUX, "musique-morceaux-600.png", 2400), "morceaux à 600 points");
	verifie(rendu(P_ALBUM, "musique-album-600.png", 2400), "un album à 600 points, le volet à droite");
	verifie(rendu(P_ARTISTES, "musique-artistes-600.png", 2400), "artistes à 600 points, le volet à droite");
	/* deux volets : la bibliothèque à gauche (320), le lecteur à droite, pas de mini-lecteur */
	zmc.width = 600;
	verifie(m_deux_volets(P_ALBUMS) && m_deux_volets(P_ALBUM) && !m_deux_volets(P_LECTEUR) && !m_deux_volets(P_FILE),
		"600 points : deux volets pour la bibliothèque, pas pour le lecteur ni la file");
	verifie(m_largeur_gauche() == 320 && m_pied(NULL, P_ALBUMS) == 70, "600 points : colonne de 320, pied sans mini-lecteur");
	m_lec.rang = -1;
	verifie(!m_deux_volets(P_ALBUMS), "rien en cours : une seule colonne, même sur grand écran");
	setenv("ZMC_RENDER_WIDTH", "900", 1);
	verifie(rendu(P_ALBUMS, "musique-albums-900.png", 3600), "albums à 900 points, le volet à droite");
	verifie(rendu(P_MORCEAUX, "musique-morceaux-900.png", 3600), "morceaux à 900 points, le volet à droite");
	zmc.width = 900;
	verifie(m_largeur_gauche() == 360, "900 points : colonne de 360");
	unsetenv("ZMC_RENDER_WIDTH");
	zmc.width = 360;
	verifie(!m_deux_volets(P_ALBUMS), "360 points : une seule colonne");

	/* ---- la rangée de cercles : deux étiquettes voisines ne se touchent pas ---- */
	{
		cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 360, 100);
		cairo_t *cr = cairo_create(s);
		struct zc_cercle c[] = {
			{ .picto = "aleatoire", .etiquette = "shuffle", .action = A_FILE_ALEA },
			{ .picto = "enregistrer", .etiquette = "save", .action = A_FILE_ENREGISTRER },
			{ .picto = "supprimer", .etiquette = "clear", .action = A_FILE_VIDER },
		};
		/* la rangée commune (shell 6, corrigée) règle le pas sur les étiquettes ; son
		 * banc vérifie l'air entre elles. Ici : trois zones, dans l'ordre, sans chevauchement. */
		zmc.n_hits = 0;
		zc_cercles(cr, c, 3, 344, 0);
		bool bon = zmc.n_hits == 3;
		for (int i = 0; bon && i < 3; i++) {
			if (i < 2)
				bon = zmc.hits[i].x + zmc.hits[i].w <= zmc.hits[i + 1].x + 0.01;
		}
		verifie(bon, "cercles « aléatoire », « enregistrer », « vider » : trois zones de toucher, dans l'ordre, sans chevauchement");
		cairo_destroy(cr);
		cairo_surface_destroy(s);
	}

	/* ---- le pied : mini-lecteur et barre basse ---- */
	zmc.page = P_ALBUMS;
	m_exemple();
	verifie(m_pied(NULL, P_ALBUMS) == 140, "pied de la bibliothèque, un morceau en cours : mini-lecteur et barre (140)");
	verifie(m_pied(NULL, P_LECTEUR) == 70, "pied du lecteur : la barre seule (70)");
	m_lec.rang = -1;
	verifie(m_pied(NULL, P_ALBUMS) == 70, "rien en cours : pas de mini-lecteur");

	/* ---- les lignes du démon ---- */
	m_lien_ligne("etat lecture rang=2 morceau=0 pos=1000 a=5000 duree=9000 alea=1 rep=un vitesse=2 volume=80 file=7 n=4 inconnu=3");
	verifie(m_lec.etat == E_LECTURE && m_lec.rang == 2 && m_lec.morceau == 0 && m_lec.pos == 1000 && m_lec.a == 5000 &&
		m_lec.duree == 9000 && m_lec.alea && m_lec.repetition == 2 && m_lec.vitesse == 2 && m_lec.volume == 80 &&
		m_lec.version_file == 7 && m_lec.n == 4, "ligne « etat » lue, champ inconnu ignoré");
	m_lien_ligne("etat pause rang=2 morceau=5 pos=2000 a=1 duree=9000 alea=0 rep=non vitesse=1 volume=80 file=7 n=4");
	verifie(m_lec.etat == E_PAUSE && m_position() == 2000 && !m_joue(), "en pause : la position ne bouge pas");
	m_lec.etat = E_LECTURE;
	m_lec.a = maintenant() - 1000;
	m_lec.vitesse = 2;
	int64_t p = m_position();
	verifie(p >= 3900 && p <= 4200, "en lecture à ×2 : pos + 2 × (maintenant - a), sans tic");
	m_lec.a = maintenant() - 60000;
	verifie(m_position() == 9000, "la position s'arrête à la durée");
	m_lien_ligne("erreur fichier illisible\t/m/a.mp3");
	verifie(!strcmp(m_lec.erreur, "fichier illisible"), "ligne « erreur » : la raison, sans le chemin");

	/* ---- l'appui long ---- */
	struct m_appui a = { 0 };
	int suite;
	verifie(m_appui_debut(&a, 1, 0) == 500, "appui : premier rappel à 500 ms");
	verifie(m_appui_temps(&a, 200, &suite) == 0 && suite == 300, "à 200 ms : rien, rappel dans 300 ms");
	verifie(m_appui_fin(&a) == APPUI_COURT, "levée à 200 ms : un suivant ordinaire");
	m_appui_debut(&a, 1, 0);
	verifie(m_appui_temps(&a, 500, &suite) == 2 && suite == 1500, "à 500 ms : ×2, rappel à 2 s");
	verifie(m_appui_temps(&a, 1200, &suite) == 0, "à 1,2 s : toujours ×2, rien de neuf");
	verifie(m_appui_temps(&a, 2000, &suite) == 4 && suite == -1, "à 2 s : ×4, plus de rappel");
	verifie(m_appui_fin(&a) == APPUI_LACHE, "levée après l'avance : retour à ×1");
	m_appui_debut(&a, -1, 1000);
	verifie(m_appui_temps(&a, 1500, &suite) == -2 && m_appui_temps(&a, 3000, &suite) == -4,
		"précédent tenu : recul ×2 puis ×4");
	verifie(m_appui_fin(&a) == APPUI_LACHE && m_appui_fin(&a) == APPUI_RIEN, "levée du recul ; une seconde levée ne fait rien");

	/* ---- la durée lisible ---- */
	char d[16];
	m_texte_duree(d, sizeof(d), 221000);
	verifie(!strcmp(d, "3:41"), "durée 221 s : « 3:41 »");
	m_texte_duree(d, sizeof(d), 3725000);
	verifie(!strcmp(d, "1:02:05"), "durée d'une heure : « 1:02:05 »");

	m_biblio_liberer(&m_biblio);
	m_detail_vider();
	printf("%s test-musique (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
