// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/contacts/tests : Contacts sans écran, sur une base d'essai
 * (fiches inventées) : la liste (favoris en tête, lettres sans accents), la
 * fiche, la modification (numéros, type, appel rapide qui suit), la recherche,
 * la suppression en deux temps, l'export vCard, et les pages en PNG.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "contacts.h"

static int ko;

static void verifie(bool vrai, const char *quoi)
{
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static bool rendu(int page, const char *nom)
{
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	if (zmc_render_png(&contacts_appli, page, 760, chemin) != 0)
		return false;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) > 0;
	cairo_surface_destroy(s);
	return bon;
}

static int64_t fiche(const char *prenom, const char *nom, const char *surnom, const char *numero, bool favori)
{
	struct zct_contact c;
	zct_contact_init(&c);
	snprintf(c.prenom, sizeof(c.prenom), "%s", prenom);
	snprintf(c.nom, sizeof(c.nom), "%s", nom);
	snprintf(c.surnom, sizeof(c.surnom), "%s", surnom);
	c.favori = favori;
	if (numero)
		zct_contact_ajouter_numero(&c, "mobile", numero);
	zct_contact_enregistrer(ct.t, &c);
	int64_t id = c.id;
	zct_contact_liberer(&c);
	return id;
}

static int rang_de(int64_t id)
{
	for (int r = 0; r < ct.n_rangs; r++)
		if (ct.rangs[r] >= 0 && ct.lignes[ct.rangs[r]].id == id)
			return r;
	return -1;
}

static void taper(const char *s)
{
	char un[5];
	while (*s) {
		int n = 1;
		while (s[n] && ((unsigned char)s[n] & 0xc0) == 0x80)
			n++;
		memcpy(un, s, (size_t)n);
		un[n] = 0;
		contacts_taper(un);
		s += n;
	}
}

int main(void)
{
	char dossier[600];
	const char *home = getenv("HOME");
	/* une base neuve à chaque passage : le dossier personnel du test est gardé d'une fois à l'autre */
	snprintf(dossier, sizeof(dossier), "%s/base-XXXXXX", home ? home : "/tmp");
	if (!mkdtemp(dossier))
		return 2;
	setenv("ZT_CELL_STATUS", "/nonexistent", 1);
	verifie(contacts_init(dossier), "la base s'ouvre");
	ct.rendu = true;
	verifie(ct.n_lignes == 0 && rendu(P_LISTE, "contacts-vide.png"), "liste vide rendue");

	int64_t elodie = fiche("Élodie", "Martin", "Lolo", "06 39 98 01 01", true);
	fiche("Zoé", "Petit", "", "0639980102", false);
	fiche("alice", "Bernard", "", "+33 6 39 98 01 03", false);
	int64_t jp = fiche("Jean-Pierre", "Dupont", "", "0639980104", false);
	fiche("Émile", "Zola", "", NULL, false);
	fiche("", "", "", "3900", false);
	contacts_recharger();
	verifie(ct.n_lignes == 7, "six fiches, la favorite deux fois (en tête et sous sa lettre)");
	verifie(ct.rangs[0] == -1000 && ct.lignes[ct.rangs[1]].id == elodie, "les favoris en tête");
	int r = rang_de(jp);
	(void)r;
	bool e_sous_e = false, sans_lettre = false;
	for (int i = 2; i < ct.n_rangs; i++) {
		if (ct.rangs[i] == -1 - 'E' && i + 1 < ct.n_rangs && ct.rangs[i + 1] >= 0)
			e_sous_e = !strcmp(ct.lignes[ct.rangs[i + 1]].affichage, "Élodie Martin");
		if (ct.rangs[i] == -1 - '#')
			sans_lettre = true;
	}
	verifie(e_sous_e, "« Élodie » sous E, pas sous #");
	verifie(sans_lettre, "une fiche sans nom (un numéro) sous #");
	verifie(rendu(P_LISTE, "contacts-liste.png"), "liste rendue");

	/* la fiche */
	verifie(contacts_ouvrir_fiche(elodie, P_LISTE) && ct.fiche.n_numeros == 1, "fiche ouverte");
	verifie(rendu(P_FICHE, "contacts-fiche.png"), "fiche rendue");
	contacts_activer(ACT_RAPIDE, 0);
	verifie(zct_rapide_rang_de(ct.t, ct.fiche.numeros[0].id) == 2, "appel rapide posé : touche 2");

	/* modifier : un numéro de plus, son type, le surnom ; l'appel rapide suit */
	contacts_activer(ACT_MODIFIER, 0);
	verifie(ct.n_numeros == 1 && ct.ids[0] == ct.fiche.numeros[0].id, "la modification garde l'identifiant du numéro");
	contacts_activer(ACT_AJOUTER_NUMERO, 0);
	zmc.page = P_MODIF;
	taper("01 99 00 01 99");
	contacts_activer(ACT_TYPE, 1);
	verifie(!strcmp(ct.types[1], "travail"), "le type tourne : domicile puis travail");
	contacts_activer(ACT_CHAMP, CH_SURNOM);
	contacts_taper("\b");
	taper("u");
	contacts_activer(ACT_CHAMP, CH_ADRESSE);
	taper("1 rue de l'Essai, 75000 Paris");
	verifie(rendu(P_MODIF, "contacts-modifier.png"), "modifier rendu");
	contacts_activer(ACT_ENREGISTRER, 0);
	verifie(ct.fiche.n_numeros == 2 && !strcmp(ct.fiche.numeros[1].type, "travail"), "deux numéros enregistrés");
	verifie(!strcmp(ct.fiche.surnom, "Lolu"), "surnom modifié");
	verifie(ct.fiche.n_adresses == 1 && strstr(ct.fiche.adresses[0].libre, "Essai"), "adresse enregistrée");
	struct zct_rapide rp;
	verifie(zct_rapide_lire(ct.t, 2, &rp) == ZCT_OK && rp.contact_id == elodie, "la tuile d'appel rapide est restée");

	/* un numéro qui ne se compose pas est refusé */
	contacts_activer(ACT_MODIFIER, 0);
	snprintf(ct.numeros[0], sizeof(ct.numeros[0]), "06abc");
	verifie(!edition_enregistrer() && ct.erreur[0], "« 06abc » refusé");
	contacts_activer(ACT_ANNULER, 0);
	contacts_ouvrir_fiche(elodie, P_LISTE);
	verifie(!strcmp(ct.fiche.numeros[0].numero, "06 39 98 01 01"), "annuler ne change rien");

	/* une fiche neuve par --add */
	zmc.page = P_MODIF;
	contacts_nouveau("0639980555");
	taper("nadia");
	verifie(!strcmp(ct.brouillon.prenom, "Nadia"), "un prénom prend une capitale");
	verifie(edition_enregistrer() && ct.fiche.n_numeros == 1 && !strcmp(ct.fiche.numeros[0].numero, "0639980555"), "fiche neuve par --add");
	int64_t nadia = ct.fiche.id;
	contacts_nouveau(NULL);
	verifie(!edition_enregistrer(), "une fiche vide est refusée");

	/* recherche sans accents, par numéro sous ses deux formes */
	zmc.page = P_RECHERCHE;
	contacts_activer(ACT_CHERCHER, 0);
	zmc.page = P_RECHERCHE;
	taper("emile");
	verifie(ct.n_trouves == 1 && !strcmp(ct.trouves[0].affichage, "Émile Zola"), "« emile » trouve Émile");
	contacts_activer(ACT_CHERCHER, 0);
	zmc.page = P_RECHERCHE;
	taper("+33639980104");
	verifie(ct.n_trouves == 1 && ct.trouves[0].id == jp, "« +33… » trouve un numéro tapé en 06");
	contacts_activer(ACT_CHERCHER, 0);
	zmc.page = P_RECHERCHE;
	taper("jean");
	verifie(rendu(P_RECHERCHE, "contacts-chercher.png"), "recherche rendue");

	/* favori depuis la fiche */
	contacts_ouvrir_fiche(jp, P_LISTE);
	contacts_activer(ACT_FAVORI, 0);
	verifie(ct.fiche.favori && ct.rangs[0] == -1000 && ct.lignes[ct.rangs[2]].id == jp, "favori : en tête de liste");

	/* export vCard dans Documents */
	contacts_ouvrir_fiche(elodie, P_LISTE);
	char vcf[700];
	snprintf(vcf, sizeof(vcf), "%s/Documents/Élodie Martin.vcf", home);
	unlink(vcf);
	contacts_activer(ACT_EXPORTER, 0);
	struct stat st;
	verifie(stat(vcf, &st) == 0 && (st.st_mode & 0777) == 0600, "vCard écrite dans Documents, en 0600");

	/* suppression en deux temps */
	contacts_ouvrir_fiche(nadia, P_LISTE);
	int avant = zct_contact_compter(ct.t);
	contacts_activer(ACT_SUPPRIMER, 0);
	verifie(zct_contact_compter(ct.t) == avant && ct.confirmer, "un premier appui demande");
	contacts_activer(ACT_SUPPRIMER, 0);
	verifie(zct_contact_compter(ct.t) == avant - 1, "le second supprime");

	/* photo : une image posée, recadrée au carré, en 0600 */
	char image[700];
	snprintf(image, sizeof(image), "%s/image.png", home);
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 300, 200);
	cairo_t *cr = cairo_create(s);
	cairo_set_source_rgb(cr, 0.2, 0.5, 0.8);
	cairo_paint(cr);
	cairo_destroy(cr);
	cairo_surface_write_to_png(s, image);
	cairo_surface_destroy(s);
	verifie(photo_contact_poser(ct.t, jp, image) == ZCT_OK, "photo posée");
	contacts_ouvrir_fiche(jp, P_LISTE);
	char chemin[800];
	snprintf(chemin, sizeof(chemin), "%s/photos/%s", dossier, ct.fiche.photo);
	verifie(ct.fiche.photo[0] && stat(chemin, &st) == 0 && (st.st_mode & 0777) == 0600, "photo en 0600 dans photos/");
	cairo_surface_t *p = photo_contact(ct.t, ct.fiche.photo, 48);
	verifie(p && cairo_image_surface_get_width(p) == 48 && cairo_image_surface_get_height(p) == 48, "vignette carrée de 48 px");
	verifie(rendu(P_FICHE, "contacts-fiche-photo.png"), "fiche avec photo rendue");
	contacts_recharger();
	verifie(rendu(P_LISTE, "contacts-liste-photo.png"), "liste avec photo rendue");
	verifie(photo_contact_retirer(ct.t, jp) == ZCT_OK && stat(chemin, &st) != 0, "photo retirée, fichier compris");

	/* Google : la page sans réglage */
	verifie(rendu(P_GOOGLE, "contacts-google.png"), "page Google rendue");
	/* tablette */
	/* toutes les pages, à 600 points (tablette) */
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	contacts_recharger();
	verifie(rendu(P_LISTE, "contacts-liste-600.png"), "liste rendue à 600 points");
	contacts_ouvrir_fiche(elodie, P_LISTE);
	verifie(rendu(P_FICHE, "contacts-fiche-600.png"), "fiche rendue à 600 points");
	ct.menu_fiche = true;
	verifie(rendu(P_FICHE, "contacts-fiche-menu-600.png"), "fiche et menu « … » rendus à 600 points");
	ct.menu_fiche = false;
	edition_commencer(&ct.fiche, NULL);
	verifie(rendu(P_MODIF, "contacts-modifier-600.png"), "modifier rendu à 600 points");
	snprintf(ct.requete, sizeof(ct.requete), "e");
	zmc.page = P_RECHERCHE;
	taper("m");
	verifie(rendu(P_RECHERCHE, "contacts-chercher-600.png"), "recherche rendue à 600 points");
	verifie(rendu(P_GOOGLE, "contacts-google-600.png"), "Google rendu à 600 points");
	unsetenv("ZMC_RENDER_WIDTH");

	printf("%s test-contacts (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
