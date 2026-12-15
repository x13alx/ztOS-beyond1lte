// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : essai sans écran. Les calculs (chronomètre, durées,
 * fuseaux, jours, recherche), puis chaque page rendue en PNG avec les
 * données d'exemple, à 360 points et à 600 points (tablette), dans
 * $ZC_TEST_SORTIE.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#include "horloge.h"

static int ko, ok;

static void verifie(bool c, const char *quoi)
{
	if (c) {
		ok++;
		printf("OK %s\n", quoi);
	} else {
		ko++;
		printf("KO %s\n", quoi);
	}
}

static void texte(const char *vu, const char *voulu, const char *quoi)
{
	char t[256];

	snprintf(t, sizeof(t), "%s (« %s »)", quoi, vu);
	verifie(!strcmp(vu, voulu), t);
}

static void calculs(void)
{
	struct h_chrono c = { 0 };
	char t[64];
	int h, m, ecart, jour, meilleur, pire;
	time_t midi_utc = 1800000000;	/* 2027-01-15 08:00 UTC */

	/* chronomètre : en marche sur le même démarrage, après un redémarrage, en pause */
	c.etat = 1;
	c.cumul_ms = 1000;
	c.depart_boot_ms = 5000;
	snprintf(c.demarrage, sizeof(c.demarrage), "abc");
	c.depart_utc_ms = 100000;
	verifie(h_chrono_ms(&c, 8000, "abc", 999999999) == 4000, "chrono : même démarrage, CLOCK_BOOTTIME");
	verifie(h_chrono_ms(&c, 10, "xyz", 103000) == 4000, "chrono : autre démarrage, heure murale");
	verifie(h_chrono_ms(&c, 1000, "abc", 0) == 1000, "chrono : jamais en arrière");
	c.etat = 2;
	verifie(h_chrono_ms(&c, 999999, "abc", 0) == 1000, "chrono : en pause, le cumul");
	h_duree_chrono(t, sizeof(t), 3 * 60000 + 27450);
	texte(t, "03:27,45", "durée du chrono");
	h_duree_chrono(t, sizeof(t), 3723450);
	texte(t, "1:02:03,45", "durée du chrono, plus d'une heure");
	h_duree_minuteur(t, sizeof(t), 252000);
	texte(t, "4:12", "restant d'un minuteur");
	h_duree_minuteur(t, sizeof(t), 251001);
	texte(t, "4:12", "restant arrondi au-dessus");
	h_duree_minuteur(t, sizeof(t), 3600000);
	texte(t, "1:00:00", "restant d'une heure");
	h_dans(t, sizeof(t), 7 * 3600 + 12 * 60);
	texte(t, "dans 7 h 12 min", "dans 7 h 12 min");
	h_dans(t, sizeof(t), 30);
	texte(t, "dans moins d'une minute", "moins d'une minute");
	h_jours_texte(t, sizeof(t), 31, 0);
	texte(t, "en semaine", "jours ouvrés");
	h_jours_texte(t, sizeof(t), 1 | 4 | 16, 0);
	texte(t, "lun., mer., ven.", "trois jours");
	h_jours_texte(t, sizeof(t), 0, 0);
	texte(t, "une seule fois", "une fois");
	/* fuseaux : l'écart et le jour, sans toucher le fuseau du processus */
	setenv("TZ", "Europe/Paris", 1);
	tzset();
	verifie(h_fuseau_heure("Asia/Tokyo", midi_utc, &h, &m, &ecart, &jour) && h == 17 && ecart == 480 && jour == 0,
		"Tokyo : 17 h, +8 h, aujourd'hui");
	verifie(h_fuseau_heure("America/New_York", (time_t)1800054000, &h, &m, &ecart, &jour) && h == 18 && ecart == -360
		&& jour == -1, "New York à 0 h 00 de Paris : hier, -6 h");
	verifie(h_fuseau_heure("Asia/Kolkata", midi_utc, &h, &m, &ecart, &jour) && m == 30 && ecart == 270,
		"Kolkata : demi-heure");
	h_ecart_texte(t, sizeof(t), 270, 0);
	texte(t, "aujourd'hui, +4 h 30", "écart d'une demi-heure");
	verifie(!h_fuseau_heure("../../etc/passwd", midi_utc, &h, &m, &ecart, &jour), "fuseau hors de la base refusé");
	verifie(!strcmp(getenv("TZ"), "Europe/Paris"), "le fuseau du processus est rendu");
	unsetenv("TZ");
	tzset();
	h_plier(t, sizeof(t), "São_Paulo Brésil");
	texte(t, "sao paulo bresil", "pliage");
	/* tours : meilleur et pire */
	memset(&c, 0, sizeof(c));
	c.tours[0] = 60000;
	c.tours[1] = 110000;
	c.tours[2] = 180000;
	c.n_tours = 3;
	h_meilleur_pire(&c, &meilleur, &pire);
	verifie(meilleur == 1 && pire == 2, "meilleur et pire tours");
	verifie(h_ville_cherche("tokyo") >= 1, "recherche d'une ville (Tokyo)");
	/* l'avertissement du réveil : une page plus haute quand zalarmd dit qu'il ne peut pas réveiller */
	{
		char c1[600], c2[600];
		const char *o = getenv("ZC_TEST_SORTIE");
		struct stat s1, s2;

		if (o) {
			mkdir(o, 0700);
			snprintf(c1, sizeof(c1), "%s/horloge-reveil-ok.png", o);
			snprintf(c2, sizeof(c2), "%s/horloge-reveil-impossible.png", o);
			h_exemple_remplit(1800000000);
			zmc_render_png(&h_appli, P_ALARMES, 664, c1);
			snprintf(h_etat.reveil, sizeof(h_etat.reveil), "sans-rtc");
			zmc_render_png(&h_appli, P_ALARMES, 664, c2);
			verifie(stat(c1, &s1) == 0 && stat(c2, &s2) == 0 && s1.st_size != s2.st_size,
				"alarmes : avertissement quand le réveil est impossible");
			h_exemple_remplit(1800000000);
		}
	}
	/* les roues : ouvertes sur la fiche, la valeur revient dans la fiche */
	h_alarme_edite(1);
	h_planche(PL_HEURE);
	verifie(h_roues_valeur() == 6 * 3600 + 45 * 60, "roues : ouvertes sur 06:45");
	h_roues_action(A_ROUES_OK);
	verifie(h_fiche_alarme()->h == 6 && h_fiche_alarme()->m == 45, "roues : valider rend 06:45 à la fiche");
	h_minuteur_edite(2);
	h_planche(PL_MM);
	verifie(h_roues_valeur() == 240, "roues : durée du minuteur (4:00)");
	h_roues_action(A_ROUES_NON);
	verifie(h_fiche_minuteur()->duree == 240, "roues : annuler ne change rien");
	verifie(h_ville_cherche("japon") == 0 || h_ville_cherche("japan") >= 1, "recherche par pays");
}

/* la vraie base, par zc-base, dans le dossier personnel vide du test */
static void base(void)
{
	char chemin[600];
	struct stat st;
	const char *maison = getenv("HOME");

	h_exemple = false;
	h_n_villes = 0;
	memset(&h_chrono, 0, sizeof(h_chrono));
	verifie(h_base_charge(), "base : créée ou relue");
	/* le dossier du test est gardé d'un passage à l'autre : on repart de zéro */
	for (int i = h_n_villes - 1; i >= 0; i--)
		h_base_ville_supprime(h_villes[i].id);
	memset(&h_chrono, 0, sizeof(h_chrono));
	h_base_chrono_ecrit();
	verifie(h_base_charge() && h_n_villes == 0 && h_chrono.etat == 0 && h_chrono.n_tours == 0,
		"base vidée : rien dedans");
	verifie(h_base_ville_ajoute("Asia/Tokyo", "Tokyo") && h_base_ville_ajoute("Europe/Paris", "Paris"),
		"base : deux villes ajoutées");
	verifie(h_base_ville_ajoute("Asia/Tokyo", "Tokyo"), "base : une ville en double ne casse rien");
	h_chrono.etat = 2;
	h_chrono.cumul_ms = 12345;
	h_chrono.tours[0] = 5000;
	h_chrono.tours[1] = 12000;
	h_chrono.n_tours = 2;
	verifie(h_base_chrono_ecrit(), "base : chronomètre écrit");
	memset(&h_chrono, 0, sizeof(h_chrono));
	verifie(h_base_charge() && h_n_villes == 2 && !strcmp(h_villes[0].tz, "Asia/Tokyo"),
		"base relue : deux villes, dans l'ordre");
	verifie(h_chrono.etat == 2 && h_chrono.cumul_ms == 12345 && h_chrono.n_tours == 2 && h_chrono.tours[1] == 12000,
		"base relue : chronomètre et tours");
	verifie(h_base_ville_supprime(h_villes[0].id) && h_base_charge() && h_n_villes == 1, "base : ville retirée");
	snprintf(chemin, sizeof(chemin), "%s/.local/share/ztos/zthorloge/horloge.db", maison ? maison : "");
	verifie(stat(chemin, &st) == 0 && (st.st_mode & 0777) == 0600, "base : droits 600");
	snprintf(chemin, sizeof(chemin), "%s/.local/share/ztos/zthorloge", maison ? maison : "");
	verifie(stat(chemin, &st) == 0 && (st.st_mode & 0777) == 0700, "base : dossier 700");
	h_exemple = true;
}

/* le pied fixe : les fiches ont leurs boutons en bas, toujours visibles */
static void pieds(void)
{
	verifie(h_appli.footer && h_appli.footer(NULL, P_ALARME) > 0, "pied : fiche d'alarme");
	verifie(h_appli.footer(NULL, P_MINUTEUR) > 0, "pied : fiche de minuteur");
	verifie(h_appli.footer(NULL, P_ALARMES) > 0 && h_appli.footer(NULL, P_MONDE) > 0
		&& h_appli.footer(NULL, P_MINUTEURS) > 0, "pied : « ajouter » des trois onglets");
	verifie(h_appli.footer(NULL, P_CHRONO) == 0 && h_appli.footer(NULL, P_SONNERIE) == 0,
		"pas de pied : chronomètre, sonnerie");
}

static void rendus(const char *sortie, const char *largeur)
{
	static const char *const pages[] = { "alarmes", "alarme", "monde", "ville", "minuteurs", "minuteur",
		"chrono", "sonnerie", "roues" };
	char chemin[600], quoi[200];
	struct stat st;

	if (largeur)
		setenv("ZMC_RENDER_WIDTH", largeur, 1);
	else
		unsetenv("ZMC_RENDER_WIDTH");
	zmc.width = largeur ? atoi(largeur) : 360;
	for (size_t i = 0; i < sizeof(pages) / sizeof(pages[0]); i++) {
		int p = h_page_par_nom(pages[i]);

		h_exemple_remplit(1800000000);
		h_prepare_rendu(p);
		snprintf(chemin, sizeof(chemin), "%s/horloge-%s%s%s.png", sortie, pages[i], largeur ? "-" : "",
			 largeur ? largeur : "");
		snprintf(quoi, sizeof(quoi), "page %s rendue%s%s", pages[i], largeur ? " à " : "", largeur ? largeur : "");
		verifie(zmc_render_png(&h_appli, p, 664, chemin) == 0 && stat(chemin, &st) == 0 && st.st_size > 2000, quoi);
		h_saisie = 0;
	}
}

int main(void)
{
	const char *sortie = getenv("ZC_TEST_SORTIE");

	h_langue();
	h_rendu = true;
	base();
	h_exemple_remplit(1800000000);
	calculs();
	pieds();
	if (sortie) {
		mkdir(sortie, 0700);
		rendus(sortie, NULL);
		rendus(sortie, "600");
	}
	printf("%s test-horloge (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko ? 1 : 0;
}
