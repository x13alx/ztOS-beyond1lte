// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : la corbeille XDG (zc-corbeille) et le journal
 * des récents (zc-ouvrir), dans un dossier personnel neuf à chaque passage.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "zc-corbeille.h"
#include "zc-ouvrir.h"

static int ko;
static char maison[512];

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static void ecrire(const char *rel, const char *texte) {
	char c[1024];
	snprintf(c, sizeof(c), "%s/%s", maison, rel);
	FILE *f = fopen(c, "w");
	if (f) {
		fputs(texte, f);
		fclose(f);
	}
}

static bool existe(const char *rel) {
	char c[1024];
	struct stat st;
	snprintf(c, sizeof(c), "%s/%s", maison, rel);
	return lstat(c, &st) == 0;
}

static const char *chemin(const char *rel) {
	static char c[4][1024];
	static int k;
	k = (k + 1) % 4;
	snprintf(c[k], sizeof(c[k]), "%s/%s", maison, rel);
	return c[k];
}

static void essais_corbeille(void) {
	char nom[256];
	struct zc_jete *l;

	verifie(zc_corbeille_lister(&l) == 0 && !l, "corbeille absente : vide, sans erreur");
	mkdir(chemin("Documents"), 0700);
	ecrire("Documents/lettre.txt", "bonjour");
	verifie(zc_corbeille_accepte(chemin("Documents/lettre.txt")), "accepte : un fichier du dossier personnel");
	verifie(!zc_corbeille_accepte(chemin("Documents/absent")), "accepte : pas un fichier absent");
	verifie(!zc_corbeille_accepte(chemin(".local/share/Trash")) && !zc_corbeille_accepte(chemin(".local")),
		"accepte : ni la corbeille ni ce qui la contient");
	verifie(zc_corbeille_jeter(chemin("Documents/lettre.txt"), nom) == ZC_CORBEILLE_OK && !strcmp(nom, "lettre.txt"),
		"jeter : OK, nom gardé");
	verifie(!existe("Documents/lettre.txt") && existe(".local/share/Trash/files/lettre.txt") &&
		existe(".local/share/Trash/info/lettre.txt.trashinfo"), "fichier dans files/, .trashinfo dans info/");
	struct stat st;
	stat(chemin(".local/share/Trash/files"), &st);
	verifie((st.st_mode & 0777) == 0700, "corbeille créée en 0700");

	ecrire("Documents/lettre.txt", "deuxième");
	verifie(zc_corbeille_jeter(chemin("Documents/lettre.txt"), nom) == ZC_CORBEILLE_OK &&
		!strcmp(nom, "lettre (2).txt"), "même nom une seconde fois : « lettre (2).txt »");

	mkdir(chemin("Documents/album"), 0700);
	ecrire("Documents/album/a.jpg", "12345");
	ecrire("Documents/album/b.jpg", "123");
	verifie(zc_corbeille_jeter(chemin("Documents/album"), nom) == ZC_CORBEILLE_OK && !strcmp(nom, "album"),
		"un dossier se jette entier");
	ecrire("Documents/nom avec é.txt", "x");
	verifie(zc_corbeille_jeter(chemin("Documents/nom avec é.txt"), nom) == ZC_CORBEILLE_OK,
		"un nom avec espace et accent");

	verifie(zc_corbeille_jeter(chemin("Documents/absent"), nom) == ZC_CORBEILLE_ABSENT, "fichier absent : ABSENT");
	verifie(zc_corbeille_jeter(chemin(".local/share/Trash/files/album"), NULL) == ZC_CORBEILLE_ECHEC,
		"la corbeille ne se jette pas elle-même");
	verifie(zc_corbeille_jeter(chemin(".local"), NULL) == ZC_CORBEILLE_ECHEC,
		"un dossier qui contient la corbeille non plus");
	if (access("/dev/shm", W_OK) == 0) {
		char ailleurs[] = "/dev/shm/zc-corbeille-XXXXXX";
		int fd = mkstemp(ailleurs);
		if (fd >= 0) {
			close(fd);
			verifie(!zc_corbeille_accepte(ailleurs), "accepte : pas un autre volume");
			verifie(zc_corbeille_jeter(ailleurs, NULL) == ZC_CORBEILLE_AUTRE_VOLUME,
				"autre volume (/dev/shm) : AUTRE_VOLUME, fichier laissé");
			unlink(ailleurs);
		}
	}

	int n = zc_corbeille_lister(&l);
	verifie(n == 4, "quatre entrées listées");
	bool trouve_album = false, origine_ok = false, accent_ok = false;
	for (int i = 0; i < n; i++) {
		if (!strcmp(l[i].nom, "album")) trouve_album = l[i].dossier && l[i].taille == 8;
		if (!strcmp(l[i].nom, "lettre (2).txt"))
			origine_ok = !strcmp(l[i].origine, chemin("Documents/lettre.txt")) && l[i].jete_le > time(NULL) - 60;
		if (!strcmp(l[i].nom, "nom avec é.txt")) accent_ok = !strcmp(l[i].origine, chemin("Documents/nom avec é.txt"));
	}
	free(l);
	verifie(trouve_album, "un dossier : marqué dossier, taille = son contenu (8 octets)");
	verifie(origine_ok, "origine et date relues du .trashinfo");
	verifie(accent_ok, "origine encodée puis décodée (espace, accent)");

	ecrire("Documents/lettre.txt", "occupé");
	verifie(zc_corbeille_restaurer("lettre.txt") == ZC_CORBEILLE_PRIS && existe(".local/share/Trash/files/lettre.txt"),
		"restaurer sur une place prise : PRIS, rien d'écrasé");
	verifie(zc_corbeille_restaurer_vers("lettre.txt", chemin("Documents/lettre (2).txt")) == ZC_CORBEILLE_OK &&
		existe("Documents/lettre (2).txt") && !existe(".local/share/Trash/info/lettre.txt.trashinfo"),
		"restaurer_vers un autre nom");
	verifie(zc_corbeille_restaurer_vers("album", "relatif/album") == ZC_CORBEILLE_ECHEC, "restaurer_vers : chemin relatif refusé");
	unlink(chemin("Documents/lettre.txt"));
	rmdir(chemin("Documents"));
	verifie(zc_corbeille_restaurer("lettre (2).txt") == ZC_CORBEILLE_OK && existe("Documents/lettre.txt"),
		"restaurer : dossier d'origine recréé");
	verifie(zc_corbeille_restaurer("../etc") == ZC_CORBEILLE_ECHEC, "un nom qui sortirait de la corbeille est refusé");
	verifie(zc_corbeille_restaurer("inconnu") == ZC_CORBEILLE_ABSENT, "entrée inconnue : ABSENT");

	verifie(zc_corbeille_supprimer("album") == ZC_CORBEILLE_OK && !existe(".local/share/Trash/files/album") &&
		!existe(".local/share/Trash/info/album.trashinfo"), "supprimer une entrée (un dossier entier)");

	/* une entrée jetée il y a 40 jours, une sans date : la purge ne prend que la première */
	ecrire(".local/share/Trash/files/vieux.txt", "v");
	ecrire(".local/share/Trash/info/vieux.txt.trashinfo", "[Trash Info]\nPath=/tmp/vieux.txt\nDeletionDate=2000-01-01T00:00:00\n");
	ecrire(".local/share/Trash/files/sans-date.txt", "s");
	verifie(zc_corbeille_purger(30) == 1 && !existe(".local/share/Trash/files/vieux.txt") &&
		existe(".local/share/Trash/files/sans-date.txt"), "purger : seulement le plus vieux que 30 jours, pas le sans date");

	ecrire(".local/share/Trash/files/recent.txt", "r");
	ecrire(".local/share/Trash/info/recent.txt.trashinfo", "[Trash Info]\nPath=/tmp/recent.txt\nDeletionDate=2026-01-01T12:00:00\n");
	struct tm tm = { .tm_year = 126, .tm_mon = 0, .tm_mday = 20, .tm_hour = 12, .tm_isdst = -1 };
	int64_t le20 = (int64_t)mktime(&tm);
	verifie(zc_corbeille_purger_a(30, le20) == 0 && existe(".local/share/Trash/files/recent.txt"),
		"purger_a : jeté il y a 19 jours, gardé");
	verifie(zc_corbeille_purger_a(30, le20 + 15 * 86400) == 1 && !existe(".local/share/Trash/files/recent.txt"),
		"purger_a : 34 jours après, parti");
	/* un nom de 250 octets (accents de 2 octets) : raccourci dans la corbeille,
	 * rendu entier à la restauration */
	char longnom[300] = "Documents/";
	for (int i = 0; i < 121; i++) strcat(longnom, "é");
	strcat(longnom, "abcd.txt");
	ecrire(longnom, "long");
	char pris[256];
	verifie(strlen(strrchr(longnom, '/') + 1) == 250 && zc_corbeille_accepte(chemin(longnom)),
		"nom de 250 octets : accepté");
	verifie(zc_corbeille_jeter(chemin(longnom), pris) == ZC_CORBEILLE_OK && strlen(pris) <= 200 &&
		!strcmp(pris + strlen(pris) - 4, ".txt") && (strlen(pris) - 4) % 2 == 0,
		"jeté sous un nom de 200 octets au plus, extension gardée, aucun « é » coupé en deux");
	verifie(!existe(longnom) && zc_corbeille_restaurer(pris) == ZC_CORBEILLE_OK && existe(longnom),
		"restauré sous son nom entier");
	unlink(chemin(longnom));
	ecrire(".local/share/Trash/info/orphelin.trashinfo", "[Trash Info]\nPath=/tmp/o\n");
	verifie(zc_corbeille_supprimer(NULL) == ZC_CORBEILLE_OK && zc_corbeille_lister(&l) == 0 &&
		!existe(".local/share/Trash/info/orphelin.trashinfo"), "tout supprimer : vide, .trashinfo orphelins compris");
}

static void essais_recents(void) {
	struct zc_recent *l;
	verifie(zc_recents(&l) == 0 && !l, "pas de journal : aucun récent");
	ecrire("a.jpg", "a");
	ecrire("b.mp3", "b");
	zc_recent_noter(chemin("a.jpg"));
	zc_recent_noter(chemin("b.mp3"));
	zc_recent_noter("relatif.txt");
	zc_recent_noter(chemin("a.jpg"));
	int n = zc_recents(&l);
	verifie(n == 2, "deux fichiers, une ligne chacun (le relatif refusé)");
	free(l);
	/* le format exact, partagé avec Fichiers */
	char f[1024], ligne[2048];
	snprintf(f, sizeof(f), "%s/.local/share/ztos/recents", maison);
	FILE *e = fopen(f, "r");
	bool format = e != NULL;
	int lignes = 0;
	while (e && fgets(ligne, sizeof(ligne), e)) {
		char *tab = strchr(ligne, '\t');
		format = format && tab && tab[1] == '/' && strtoll(ligne, NULL, 10) > 1700000000;
		lignes++;
	}
	if (e) fclose(e);
	verifie(format && lignes == 2, "journal : « secondes<TAB>chemin », une ligne par fichier");
	/* ordre : on écrit à la main deux dates différentes */
	e = fopen(f, "w");
	fprintf(e, "100\t%s\n300\t%s\n200\t%s\n", chemin("a.jpg"), chemin("b.mp3"), chemin("disparu.txt"));
	fclose(e);
	n = zc_recents(&l);
	verifie(n == 2 && !strcmp(l[0].chemin, chemin("b.mp3")) && l[0].ouvert_le == 300,
		"du plus récent au plus ancien, fichiers disparus retirés");
	free(l);
	for (int i = 0; i < 205; i++) {
		char r[64];
		snprintf(r, sizeof(r), "r%03d", i);
		ecrire(r, "r");
		zc_recent_noter(chemin(r));
	}
	e = fopen(f, "r");
	lignes = 0;
	while (e && fgets(ligne, sizeof(ligne), e)) lignes++;
	if (e) fclose(e);
	verifie(lignes == 200, "200 lignes au plus");
	zc_recents_vider();
	verifie(zc_recents(&l) == 0, "vider");

	verifie(zc_appli_pour("/x/photo.JPG") && !strcmp(zc_appli_pour("/x/photo.JPG"), "ztgalerie"), "image : ztgalerie");
	verifie(zc_appli_pour("/x/film.mp4") && !strcmp(zc_appli_pour("/x/film.mp4"), "ztgalerie"), "vidéo : ztgalerie");
	verifie(zc_appli_pour("/x/chant.flac") && !strcmp(zc_appli_pour("/x/chant.flac"), "ztmusique"), "son : ztmusique");
	verifie(zc_appli_pour("/x/page.html") && !strcmp(zc_appli_pour("/x/page.html"), "ztnavigateur"), "web : ztnavigateur");
	verifie(!zc_appli_pour("/x/notes.zip"), "archive : aucune des nôtres");
	verifie(zc_appli_pour("/x/guide.pdf") && !strcmp(zc_appli_pour("/x/guide.pdf"), "ztpdf"), "PDF : ztpdf");

	/* ouvrir : un faux ztgalerie dans le PATH écrit ce qu'il reçoit */
	char bin[1024], prog[1100], temoin[1100];
	snprintf(bin, sizeof(bin), "%s/bin", maison);
	mkdir(bin, 0700);
	snprintf(prog, sizeof(prog), "%s/ztgalerie", bin);
	snprintf(temoin, sizeof(temoin), "%s/temoin", maison);
	FILE *p = fopen(prog, "w");
	fprintf(p, "#!/bin/sh\necho \"$1\" > \"%s.tmp\" && exec /bin/mv \"%s.tmp\" \"%s\"\n", temoin, temoin, temoin);
	fclose(p);
	chmod(prog, 0700);
	setenv("PATH", bin, 1);
	verifie(zc_ouvrir(chemin("a.jpg")), "ouvrir une image : lancé");
	bool recu = false;
	for (int i = 0; i < 200 && !recu; i++) {
		FILE *t = fopen(temoin, "r");
		if (t) {
			recu = fgets(ligne, sizeof(ligne), t) && !strncmp(ligne, chemin("a.jpg"), strlen(chemin("a.jpg")));
			fclose(t);
		}
		if (!recu) usleep(10000);
	}
	verifie(recu, "le programme a reçu le chemin");
	verifie(zc_recents(&l) == 1 && !strcmp(l[0].chemin, chemin("a.jpg")), "et le fichier est noté dans les récents");
	free(l);
	verifie(!zc_ouvrir(chemin("notes.zip")), "rien pour l'ouvrir (ni appli, ni xdg-open) : faux");

	/* le choix « toujours » (mimeapps.list) passe avant la Galerie */
	char appdir[1024], desk[1100], retenue[1100], temoin2[1100], cfg[1024], mimeapps[1100];
	snprintf(appdir, sizeof(appdir), "%s/.local/share/applications", maison);
	snprintf(desk, sizeof(desk), "%s/zt-essai-retenue.desktop", appdir);
	snprintf(retenue, sizeof(retenue), "%s/retenue", bin);
	snprintf(temoin2, sizeof(temoin2), "%s/temoin-retenue", maison);
	snprintf(cfg, sizeof(cfg), "%s/.config", maison);
	snprintf(mimeapps, sizeof(mimeapps), "%s/mimeapps.list", cfg);
	char cmd[1300];
	snprintf(cmd, sizeof(cmd), "/bin/mkdir -p '%s' '%s'", appdir, cfg);
	if (system(cmd) != 0) {}
	p = fopen(retenue, "w");
	fprintf(p, "#!/bin/sh\necho \"$1\" > \"%s.tmp\" && exec /bin/mv \"%s.tmp\" \"%s\"\n", temoin2, temoin2, temoin2);
	fclose(p);
	chmod(retenue, 0700);
	p = fopen(desk, "w");
	fprintf(p, "[Desktop Entry]\nType=Application\nName=Retenue\nExec=%s %%f\nMimeType=image/jpeg;\n", retenue);
	fclose(p);
	p = fopen(mimeapps, "w");
	fprintf(p, "[Default Applications]\nimage/jpeg=zt-essai-retenue.desktop\n");
	fclose(p);
	setenv("XDG_DATA_HOME", "", 1);
	unsetenv("XDG_DATA_HOME");
	unsetenv("XDG_CONFIG_HOME");
	unlink(temoin);
	verifie(zc_ouvrir(chemin("a.jpg")), "choix « toujours » posé : ouvert");
	recu = false;
	for (int i = 0; i < 200 && !recu; i++) {
		FILE *t = fopen(temoin2, "r");
		if (t) {
			recu = fgets(ligne, sizeof(ligne), t) && !strncmp(ligne, chemin("a.jpg"), strlen(chemin("a.jpg")));
			fclose(t);
		}
		if (!recu) usleep(10000);
	}
	verifie(recu && access(temoin, F_OK) != 0, "c'est l'appli retenue qui l'a reçu, pas la Galerie");
	verifie(!zc_ouvrir("relatif.jpg"), "chemin relatif : faux");
}

int main(void) {
	const char *h = getenv("HOME");
	snprintf(maison, sizeof(maison), "%s/corbeille-XXXXXX", h ? h : "/tmp");
	if (!mkdtemp(maison)) {
		perror("mkdtemp");
		return 1;
	}
	setenv("HOME", maison, 1);
	unsetenv("XDG_DATA_HOME");
	essais_corbeille();
	essais_recents();
	printf("%s test-corbeille (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
