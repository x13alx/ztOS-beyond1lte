// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers, tests : favoris (premier lancement, ajout, retrait, suivi d'un
// renommage), récents (journal commun, doublons, plafond, sept jours) et
// recherche (mots, accents, cachés, corbeille, plafond, annulation).
#include "essai.h"
#include "../zf-chemin.h"
#include "../zf-listes.h"
#include "../zf-recherche.h"

#include <poll.h>
#include <time.h>

static void favoris(void) {
	struct zf_favoris f;
	/* premier lancement : les dossiers XDG qui existent, dans l'ordre */
	fais_dossier("maison/Documents");
	fais_dossier("maison/Music");
	zf_favoris_charge(&f);
	EGAL_ENTIER(f.n, 2);
	EGAL_TEXTE(f.chemins[0], sous("maison/Documents"));
	EGAL_TEXTE(f.chemins[1], sous("maison/Music"));
	VRAI(existe("maison/.config/ztos/fichiers/favoris"));
	zf_favoris_libere(&f);

	/* second lancement : le fichier fait foi, même si un dossier est né depuis */
	fais_dossier("maison/Videos");
	zf_favoris_charge(&f);
	EGAL_ENTIER(f.n, 2);

	fais_dossier("maison/projets");
	fais_dossier("maison/projets/ztos");
	fais_fichier("maison/projets/ztos/notes.txt", "n");
	EGAL_ENTIER(zf_favoris_ajoute(&f, sous("maison/projets")), 0);
	EGAL_ENTIER(zf_favoris_ajoute(&f, sous("maison/projets/ztos/notes.txt")), 0);
	EGAL_ENTIER(zf_favoris_ajoute(&f, sous("maison/projets")), EEXIST);
	EGAL_ENTIER(zf_favoris_ajoute(&f, "relatif"), EINVAL);
	EGAL_ENTIER(zf_favoris_ajoute(&f, "/a\nb"), EINVAL);
	EGAL_ENTIER(f.n, 4);
	VRAI(zf_favoris_contient(&f, sous("maison/projets")));
	VRAI(!zf_favoris_contient(&f, sous("maison/projet")));

	/* un renommage fait dans l'appli : le favori suit, et ce qui est dessous */
	VRAI(zf_favoris_deplace(&f, sous("maison/projets"), sous("maison/travaux")));
	VRAI(zf_favoris_contient(&f, sous("maison/travaux")));
	VRAI(zf_favoris_contient(&f, sous("maison/travaux/ztos/notes.txt")));
	VRAI(!zf_favoris_contient(&f, sous("maison/projets")));
	VRAI(!zf_favoris_deplace(&f, sous("maison/inconnu"), sous("maison/x")));
	/* « /a/b » ne suit pas un renommage de « /a/bc » */
	VRAI(!zf_favoris_deplace(&f, sous("maison/trav"), sous("maison/x")));

	EGAL_ENTIER(zf_favoris_retire(&f, sous("maison/Music")), 0);
	EGAL_ENTIER(zf_favoris_retire(&f, sous("maison/Music")), ENOENT);
	EGAL_ENTIER(f.n, 3);
	zf_favoris_libere(&f);

	/* relu tel qu'écrit ; lignes vides, doublons et chemins relatifs ignorés */
	zf_favoris_charge(&f);
	EGAL_ENTIER(f.n, 3);
	EGAL_TEXTE(f.chemins[0], sous("maison/Documents"));
	EGAL_TEXTE(f.chemins[1], sous("maison/travaux"));
	zf_favoris_libere(&f);
	fais_fichier("maison/.config/ztos/fichiers/favoris", "\n/un\nrelatif\n/un\n/deux\n");
	zf_favoris_charge(&f);
	EGAL_ENTIER(f.n, 2);
	zf_favoris_libere(&f);
	/* un fichier vide reste vide : l'utilisateur a tout retiré */
	fais_fichier("maison/.config/ztos/fichiers/favoris", "");
	zf_favoris_charge(&f);
	EGAL_ENTIER(f.n, 0);
	zf_favoris_libere(&f);
}

static void recents(void) {
	struct zf_recent *l;
	EGAL_ENTIER(zf_recents_liste(&l, 0), 0);
	fais_fichier("maison/a.txt", "a");
	fais_fichier("maison/b.txt", "b");
	fais_fichier("maison/c.txt", "c");
	EGAL_ENTIER(zf_recents_note(sous("maison/a.txt"), 1000), 0);
	EGAL_ENTIER(zf_recents_note(sous("maison/b.txt"), 2000), 0);
	EGAL_ENTIER(zf_recents_note(sous("maison/c.txt"), 3000), 0);
	EGAL_ENTIER(zf_recents_note(sous("maison/a.txt"), 4000), 0);	/* rouvert : une seule ligne */
	EGAL_ENTIER(zf_recents_note("relatif", 5000), EINVAL);
	EGAL_ENTIER(zf_recents_note("/a\nb", 5000), EINVAL);
	int n = zf_recents_liste(&l, 0);
	EGAL_ENTIER(n, 3);
	EGAL_TEXTE(l[0].chemin, sous("maison/a.txt"));
	EGAL_ENTIER(l[0].ouvert_le, 4000);
	EGAL_TEXTE(l[1].chemin, sous("maison/c.txt"));
	EGAL_TEXTE(l[2].chemin, sous("maison/b.txt"));
	zf_recents_libere(l, n);
	/* le format du journal commun : « secondes<TAB>chemin » */
	char attendu[2048];
	snprintf(attendu, sizeof(attendu), "4000\t%s\n", sous("maison/a.txt"));
	VRAI(!strncmp(contenu_de("maison/.local/share/ztos/recents"), attendu, strlen(attendu)));

	/* ces sept derniers jours ; un fichier disparu n'est plus montré */
	n = zf_recents_liste(&l, 2500);
	EGAL_ENTIER(n, 2);
	zf_recents_libere(l, n);
	unlink(sous("maison/c.txt"));
	n = zf_recents_liste(&l, 0);
	EGAL_ENTIER(n, 2);
	EGAL_TEXTE(l[1].chemin, sous("maison/b.txt"));
	zf_recents_libere(l, n);

	/* une ligne abîmée ou écrite par une autre appli ne casse rien */
	fais_fichier("maison/.local/share/ztos/recents", "n'importe quoi\n\n123\trelatif\n-5\t/x\n");
	EGAL_ENTIER(zf_recents_liste(&l, 0), 0);
	EGAL_ENTIER(zf_recents_note(sous("maison/b.txt"), 6000), 0);
	n = zf_recents_liste(&l, 0);
	EGAL_ENTIER(n, 1);
	zf_recents_libere(l, n);

	/* plafond : 200 lignes, les plus anciennes partent */
	fais_dossier("maison/beaucoup");
	char rel[64];
	for (int i = 0; i < 230; i++) {
		snprintf(rel, sizeof(rel), "maison/beaucoup/f%03d", i);
		fais_fichier(rel, "");
		zf_recents_note(sous(rel), 10000 + i);
	}
	n = zf_recents_liste(&l, 0);
	EGAL_ENTIER(n, 200);
	EGAL_TEXTE(l[0].chemin, sous("maison/beaucoup/f229"));
	EGAL_TEXTE(l[199].chemin, sous("maison/beaucoup/f030"));
	zf_recents_libere(l, n);

	zf_recents_vide();
	EGAL_ENTIER(zf_recents_liste(&l, 0), 0);
	VRAI(!existe("maison/.local/share/ztos/recents"));
}

/* Attend la fin du parcours (10 s au plus). */
static void attend(struct zf_recherche *r, struct zf_resultats *res) {
	for (int tours = 0; tours < 1000 && res->en_cours; tours++) {
		struct pollfd p = { zf_recherche_fd(r), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) zf_recherche_recolte(r, res);
	}
	VRAI(!res->en_cours);
}

static bool a_trouve(const struct zf_resultats *res, const char *relatif) {
	const char *chemin = sous(relatif);
	for (int i = 0; i < res->n; i++)
		if (!strcmp(res->t[i].chemin, chemin)) return true;
	return false;
}

static void recherche(void) {
	fais_dossier("maison/Documents/Impôts 2026");
	fais_fichier("maison/Documents/Impôts 2026/Résumé final.pdf", "pdf pdf");
	fais_fichier("maison/Documents/resume.txt", "r");
	fais_fichier("maison/Documents/autre.txt", "a");
	fais_dossier("maison/.cache");
	fais_fichier("maison/.cache/resume-cache", "c");
	fais_fichier("maison/.resume-cache", "c");
	fais_dossier("maison/.local/share/Trash/files");
	fais_fichier("maison/.local/share/Trash/files/resume-jete.txt", "j");
	fais_dossier("maison/Resume");
	/* un lien vers un dossier n'est pas parcouru (pas de boucle) */
	if (symlink(sous("maison"), sous("maison/Documents/boucle")) < 0) perror("symlink");

	struct zf_recherche *r = zf_recherche_cree();
	VRAI(r != NULL);
	if (!r) return;
	struct zf_resultats res = { 0 };

	zf_recherche_lance(r, &res, sous("maison"), "resume", false);
	VRAI(res.en_cours);
	attend(r, &res);
	EGAL_ENTIER(res.n, 3);
	VRAI(a_trouve(&res, "maison/Documents/Impôts 2026/Résumé final.pdf"));
	VRAI(a_trouve(&res, "maison/Documents/resume.txt"));
	VRAI(a_trouve(&res, "maison/Resume"));
	VRAI(!res.plafond);
	/* le plus proche de la racine arrive d'abord */
	EGAL_TEXTE(res.t[0].chemin, sous("maison/Resume"));
	VRAI(res.t[0].dossier);
	for (int i = 0; i < res.n; i++)
		if (!strcmp(res.t[i].chemin, sous("maison/Documents/Impôts 2026/Résumé final.pdf"))) {
			EGAL_ENTIER(res.t[i].taille, 7);
			VRAI(!res.t[i].dossier);
			VRAI(res.t[i].modifie > 0);
		}

	/* avec accents et majuscules dans les mots ; plusieurs mots : tous */
	zf_recherche_lance(r, &res, sous("maison"), "  RÉSUMÉ  final ", false);
	attend(r, &res);
	EGAL_ENTIER(res.n, 1);
	VRAI(a_trouve(&res, "maison/Documents/Impôts 2026/Résumé final.pdf"));
	/* le mot est cherché dans le nom, pas dans le chemin */
	zf_recherche_lance(r, &res, sous("maison"), "impots", false);
	attend(r, &res);
	EGAL_ENTIER(res.n, 1);
	VRAI(res.t[0].dossier);

	/* avec les cachés : la corbeille reste écartée */
	zf_recherche_lance(r, &res, sous("maison"), "resume", true);
	attend(r, &res);
	EGAL_ENTIER(res.n, 5);
	VRAI(a_trouve(&res, "maison/.cache/resume-cache"));
	VRAI(a_trouve(&res, "maison/.resume-cache"));
	VRAI(!a_trouve(&res, "maison/.local/share/Trash/files/resume-jete.txt"));

	/* rien, mots vides, racine absente */
	zf_recherche_lance(r, &res, sous("maison"), "introuvable", false);
	attend(r, &res);
	EGAL_ENTIER(res.n, 0);
	zf_recherche_lance(r, &res, sous("maison"), "   ", false);
	VRAI(!res.en_cours);
	EGAL_ENTIER(res.n, 0);
	zf_recherche_lance(r, &res, sous("absent"), "resume", false);
	attend(r, &res);
	EGAL_ENTIER(res.n, 0);

	/* plafond */
	fais_dossier("maison/masse");
	char rel[64];
	for (int i = 0; i < 700; i++) {
		snprintf(rel, sizeof(rel), "maison/masse/piece-%03d", i);
		fais_fichier(rel, "");
	}
	zf_recherche_lance(r, &res, sous("maison"), "piece", false);
	attend(r, &res);
	EGAL_ENTIER(res.n, ZF_RECHERCHE_PLAFOND);
	VRAI(res.plafond);

	/* chaque frappe annule la précédente : seule la dernière compte */
	zf_recherche_lance(r, &res, sous("maison"), "p", false);
	zf_recherche_lance(r, &res, sous("maison"), "pi", false);
	zf_recherche_lance(r, &res, sous("maison"), "autre", false);
	attend(r, &res);
	EGAL_ENTIER(res.n, 1);
	VRAI(a_trouve(&res, "maison/Documents/autre.txt"));

	/* arrêt : plus rien n'arrive, le descripteur se tait */
	zf_recherche_lance(r, &res, sous("maison"), "piece", false);
	zf_recherche_arrete(r, &res);
	VRAI(!res.en_cours);
	struct timespec t = { 0, 100 * 1000 * 1000 };
	nanosleep(&t, NULL);
	int avant = res.n;
	zf_recherche_recolte(r, &res);
	EGAL_ENTIER(res.n, avant);
	struct pollfd p = { zf_recherche_fd(r), POLLIN, 0 };
	EGAL_ENTIER(poll(&p, 1, 50), 0);

	/* destruction pendant un parcours */
	zf_recherche_lance(r, &res, sous("maison"), "piece", false);
	zf_recherche_detruit(r);
	zf_resultats_libere(&res);
}

int main(void) {
	racine_cree();
	fais_dossier("maison");
	setenv("HOME", sous("maison"), 1);
	unsetenv("XDG_DATA_HOME");
	unsetenv("XDG_CONFIG_HOME");
	favoris();
	recents();
	recherche();
	racine_retire();
	return bilan("test-listes");
}
