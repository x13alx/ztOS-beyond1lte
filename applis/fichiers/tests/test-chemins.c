// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers, tests : chemins (dossiers XDG, gardes), accord avec la
// corbeille commune (zc-corbeille, shell 3 : la seule de ztOS), et
// suppression définitive d'un arbre. Le dossier personnel est un faux, sous le dossier temporaire.
#include "essai.h"
#include "../zf-chemin.h"
#include "../zf-supprime.h"
#include "zc-corbeille.h"
#include "../zf-texte.h"

#include <dirent.h>
#include <stdatomic.h>
#include <time.h>

/* Nombre de fichiers temporaires d'écriture restés dans un dossier. */
static int restes_tmp(const char *relatif) {
	DIR *dir = opendir(sous(relatif));
	int n = 0;
	struct dirent *de;
	while (dir && (de = readdir(dir)))
		if (strstr(de->d_name, ".tmp.")) n++;
	if (dir) closedir(dir);
	return n;
}

static void chemins(void) {
	char t[ZF_CHEMIN_MAX];
	VRAI(zf_joint(t, sizeof(t), "/a/b", "c")); EGAL_TEXTE(t, "/a/b/c");
	VRAI(zf_joint(t, sizeof(t), "/", "c")); EGAL_TEXTE(t, "/c");
	VRAI(zf_joint(t, sizeof(t), "/a/", "c")); EGAL_TEXTE(t, "/a/c");
	VRAI(!zf_joint(t, 4, "/a/b", "c"));
	VRAI(zf_parent(t, sizeof(t), "/a/b/c")); EGAL_TEXTE(t, "/a/b");
	VRAI(zf_parent(t, sizeof(t), "/a")); EGAL_TEXTE(t, "/");
	VRAI(zf_parent(t, sizeof(t), "/")); EGAL_TEXTE(t, "/");
	EGAL_TEXTE(zf_nom("/a/b/c.txt"), "c.txt");
	VRAI(zf_est_sous("/a/b", "/a/b"));
	VRAI(zf_est_sous("/a/b/c", "/a/b"));
	VRAI(!zf_est_sous("/a/bc", "/a/b"));
	VRAI(zf_est_sous("/a", "/"));
	VRAI(!zf_est_sous("/a", "/a/b"));

	VRAI(zf_nom_numero(t, sizeof(t), "a.txt", 1, false)); EGAL_TEXTE(t, "a.txt");
	VRAI(zf_nom_numero(t, sizeof(t), "a.txt", 2, false)); EGAL_TEXTE(t, "a (2).txt");
	VRAI(zf_nom_numero(t, sizeof(t), "archive.tar.gz", 3, false)); EGAL_TEXTE(t, "archive (3).tar.gz");
	VRAI(zf_nom_numero(t, sizeof(t), "sans", 2, false)); EGAL_TEXTE(t, "sans (2)");
	VRAI(zf_nom_numero(t, sizeof(t), "v1.2", 2, true)); EGAL_TEXTE(t, "v1.2 (2)");
	VRAI(zf_nom_numero(t, sizeof(t), ".cache", 2, false)); EGAL_TEXTE(t, ".cache (2)");

	/* dossiers XDG : sans user-dirs.dirs, les noms anglais d'usage */
	VRAI(zf_dossier_xdg("DOWNLOAD", t, sizeof(t))); EGAL_TEXTE(t, sous("maison/Downloads"));
	fais_dossier("maison/.config");
	fais_fichier("maison/.config/user-dirs.dirs",
		"# commentaire\n"
		"XDG_DOWNLOAD_DIR=\"$HOME/Téléchargements\"\n"
		"XDG_PICTURES_DIR=\"/ailleurs/Images/\"\n"
		"XDG_DESKTOP_DIR=\"$HOME/\"\n");
	VRAI(zf_dossier_xdg("DOWNLOAD", t, sizeof(t))); EGAL_TEXTE(t, sous("maison/Téléchargements"));
	VRAI(zf_dossier_xdg("PICTURES", t, sizeof(t))); EGAL_TEXTE(t, "/ailleurs/Images");
	VRAI(zf_dossier_xdg("MUSIC", t, sizeof(t))); EGAL_TEXTE(t, sous("maison/Music"));
	/* « désactivé » ($HOME/) : repli sur le nom d'usage, jamais le dossier personnel */
	VRAI(zf_dossier_xdg("DESKTOP", t, sizeof(t))); EGAL_TEXTE(t, sous("maison/Desktop"));
	VRAI(!zf_dossier_xdg("INCONNU", t, sizeof(t)));

	VRAI(zf_protege("/"));
	VRAI(zf_protege(sous("maison")));
	VRAI(zf_protege(racine));	/* contient le dossier personnel */
	VRAI(zf_protege(sous("maison/Téléchargements")));
	VRAI(!zf_protege(sous("maison/Téléchargements/a.txt")));
	VRAI(!zf_protege(sous("maison/projet")));
	/* revue du shell 24, défauts 1 et 4 : jugé sur le chemin réel */
	fais_dossier("maison/Documents");
	if (symlink(sous("maison"), sous("maison/raccourci")) < 0) perror("symlink");
	if (symlink("/", sous("maison/vers-racine")) < 0) perror("symlink");
	VRAI(zf_protege(sous("maison/raccourci/Documents")));	/* XDG, par le lien */
	VRAI(zf_protege(sous("maison/raccourci/Téléchargements")));
	VRAI(!zf_protege(sous("maison/raccourci")));		/* le lien lui-même : supprimable comme lien */
	VRAI(zf_protege(sous("maison/vers-racine/tmp/..")));	/* « .. » : le dossier désigné, la racine */
	fais_dossier("maison/projet");
	VRAI(zf_protege(sous("maison/projet/../Documents")));
	VRAI(!zf_protege(sous("maison/raccourci/Documents/a.txt")));
	unlink(sous("maison/raccourci"));
	unlink(sous("maison/vers-racine"));
	VRAI(zf_pseudo_systeme("/dev/block/sda1"));
	VRAI(zf_pseudo_systeme("/proc"));
	VRAI(zf_pseudo_systeme("/sys/class"));
	VRAI(!zf_pseudo_systeme("/device"));
	VRAI(!zf_pseudo_systeme(sous("maison")));

	/* écriture atomique et lecture */
	EGAL_ENTIER(zf_ecrit_atomique(sous("maison/f.txt"), "bonjour\n", 8, 0600), 0);
	EGAL_TEXTE(contenu_de("maison/f.txt"), "bonjour\n");
	EGAL_ENTIER(zf_ecrit_atomique(sous("maison/f.txt"), "x", 1, 0600), 0);
	EGAL_TEXTE(contenu_de("maison/f.txt"), "x");
	EGAL_ENTIER(restes_tmp("maison"), 0);
	EGAL_ENTIER(zf_cree_dossiers(sous("maison/p/q/r"), 0755), 0);
	VRAI(existe("maison/p/q/r"));
	EGAL_ENTIER(zf_cree_dossiers(sous("maison/f.txt/x"), 0755), ENOTDIR);
}

/* L'accord avec la corbeille commune (zc-corbeille, shell 3) : ce que
 * Fichiers y met par ses opérations se lit, se restaure, et la recherche
 * l'écarte (même dossier que zf_dossier_corbeille). */
static void accord(void) {
	char t[ZF_CHEMIN_MAX];
	VRAI(zf_dossier_corbeille(t, sizeof(t)));
	EGAL_TEXTE(t, sous("maison/.local/share/Trash"));
	fais_dossier("maison/doc");
	fais_fichier("maison/doc/a.txt", "a");
	VRAI(zc_corbeille_accepte(sous("maison/doc/a.txt")));
	VRAI(!zc_corbeille_accepte(sous("maison/.local/share")));
	char nom[256];
	EGAL_ENTIER(zc_corbeille_jeter(sous("maison/doc/a.txt"), nom), ZC_CORBEILLE_OK);
	VRAI(existe("maison/.local/share/Trash/files/a.txt"));
	VRAI(existe("maison/.local/share/Trash/info/a.txt.trashinfo"));
	struct zc_jete *l;
	EGAL_ENTIER(zc_corbeille_lister(&l), 1);
	EGAL_TEXTE(l[0].origine, sous("maison/doc/a.txt"));
	free(l);
	EGAL_ENTIER(zc_corbeille_restaurer("a.txt"), ZC_CORBEILLE_OK);
	EGAL_TEXTE(contenu_de("maison/doc/a.txt"), "a");
	EGAL_ENTIER(zc_corbeille_lister(&l), 0);
}

static void arbre(void) {
	fais_dossier("maison/gros");
	fais_dossier("maison/gros/a");
	fais_dossier("maison/gros/a/b");
	fais_fichier("maison/gros/a/b/f1", "1");
	fais_fichier("maison/gros/f2", "2");
	fais_fichier("maison/dehors.txt", "précieux");
	/* un lien vers l'extérieur n'est jamais suivi */
	if (symlink(sous("maison/dehors.txt"), sous("maison/gros/lien")) < 0) perror("symlink");
	if (symlink(sous("maison/doc"), sous("maison/gros/lien-dossier")) < 0) perror("symlink");
	EGAL_ENTIER(zf_supprime_arbre(sous("maison/gros"), NULL), 0);
	VRAI(!existe("maison/gros"));
	EGAL_TEXTE(contenu_de("maison/dehors.txt"), "précieux");
	VRAI(existe("maison/doc/a.txt"));

	EGAL_ENTIER(zf_supprime_arbre(sous("maison/absent"), NULL), ENOENT);
	EGAL_ENTIER(zf_supprime_arbre("relatif", NULL), EINVAL);
	EGAL_ENTIER(zf_supprime_arbre(sous("maison/doc/.."), NULL), EINVAL);

	/* annulation : rien n'est supprimé si le drapeau est déjà levé */
	fais_dossier("maison/garde");
	fais_fichier("maison/garde/f", "f");
	atomic_bool stop = true;
	EGAL_ENTIER(zf_supprime_arbre(sous("maison/garde"), &stop), ECANCELED);
	VRAI(existe("maison/garde/f"));

	/* un dossier qu'on ne peut pas vider : l'erreur remonte, le reste part */
	if (geteuid() != 0) {
		fais_dossier("maison/mixte");
		fais_dossier("maison/mixte/ferme");
		fais_fichier("maison/mixte/ferme/f", "f");
		fais_fichier("maison/mixte/libre", "l");
		chmod(sous("maison/mixte/ferme"), 0500);
		EGAL_ENTIER(zf_supprime_arbre(sous("maison/mixte"), NULL), EACCES);
		VRAI(!existe("maison/mixte/libre"));
		VRAI(existe("maison/mixte/ferme/f"));
		chmod(sous("maison/mixte/ferme"), 0700);
	}
}

int main(void) {
	racine_cree();
	fais_dossier("maison");
	setenv("HOME", sous("maison"), 1);
	unsetenv("XDG_DATA_HOME");
	unsetenv("XDG_CONFIG_HOME");
	chemins();
	accord();
	arbre();
	racine_retire();
	return bilan("test-chemins");
}
