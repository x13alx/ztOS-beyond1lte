// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers, tests : renommage, nouveau dossier, et la file des opérations
// (copie, duplication, déplacement, corbeille, suppression ; conflits,
// fusion, annulation, gardes, autre système de fichiers).
#include "essai.h"
#include "../zf-chemin.h"
#include "../zf-ops.h"

#include <dirent.h>
#include <poll.h>
#include <time.h>
#include <utime.h>

static struct zf_ops *ops;
static unsigned vues;	/* opérations finies déjà vues */

/* Attend la fin de la prochaine opération (20 s au plus). Répond `choix` à
 * chaque conflit (ZF_C_DEMANDE : aucun conflit n'est attendu). Rend le
 * nombre de conflits vus. */
static int attend(struct zf_bilan *b, enum zf_conflit choix, bool pour_la_suite) {
	struct zf_avance a;
	int conflits = 0;
	for (int tours = 0; tours < 2000; tours++) {
		struct pollfd p = { zf_ops_fd(ops), POLLIN, 0 };
		poll(&p, 1, 10);
		zf_ops_etat(ops, &a);
		if (a.conflit) {
			conflits++;
			VRAI(choix != ZF_C_DEMANDE);
			zf_ops_repond(ops, choix == ZF_C_DEMANDE ? ZF_C_PASSE : choix, pour_la_suite);
			/* laisse le fil reprendre avant de relire l'état */
			struct timespec t = { 0, 5 * 1000 * 1000 };
			nanosleep(&t, NULL);
			continue;
		}
		if (a.finies > vues) {
			vues++;	/* une à la fois : deux peuvent finir entre deux lectures */
			*b = a.dernier;
			return conflits;
		}
	}
	VRAI(!"opération jamais finie");
	memset(b, 0, sizeof(*b));
	return conflits;
}

static int lance1(enum zf_op op, const char *source, const char *arrivee) {
	const char *sources[1] = { source };
	return zf_ops_lance(ops, op, sources, 1, arrivee);
}

static int restes_part(const char *relatif) {
	DIR *dir = opendir(sous(relatif));
	int n = 0;
	struct dirent *de;
	while (dir && (de = readdir(dir)))
		if (strstr(de->d_name, ".part")) n++;
	if (dir) closedir(dir);
	return n;
}

static void immediat(void) {
	EGAL_ENTIER(zf_nom_valide("a.txt"), 0);
	EGAL_ENTIER(zf_nom_valide(""), EINVAL);
	EGAL_ENTIER(zf_nom_valide("."), EINVAL);
	EGAL_ENTIER(zf_nom_valide(".."), EINVAL);
	EGAL_ENTIER(zf_nom_valide("a/b"), EINVAL);
	char long_nom[300];
	memset(long_nom, 'x', 256);
	long_nom[256] = 0;
	EGAL_ENTIER(zf_nom_valide(long_nom), ENAMETOOLONG);

	fais_dossier("maison/r");
	fais_fichier("maison/r/a.txt", "a");
	fais_fichier("maison/r/b.txt", "b");
	EGAL_ENTIER(zf_renomme(sous("maison/r/a.txt"), "c.txt"), 0);
	VRAI(existe("maison/r/c.txt") && !existe("maison/r/a.txt"));
	EGAL_ENTIER(zf_renomme(sous("maison/r/c.txt"), "b.txt"), EEXIST);
	EGAL_TEXTE(contenu_de("maison/r/b.txt"), "b");
	EGAL_ENTIER(zf_renomme(sous("maison/r/c.txt"), "c.txt"), 0);
	EGAL_ENTIER(zf_renomme(sous("maison/r/c.txt"), "x/y"), EINVAL);
	EGAL_ENTIER(zf_renomme(sous("maison/r/absent"), "z"), ENOENT);
	EGAL_ENTIER(zf_renomme(sous("maison"), "autre"), EPERM);
	EGAL_ENTIER(zf_renomme("/proc/version", "autre"), EPERM);

	char pris[256];
	EGAL_ENTIER(zf_nouveau_dossier(sous("maison/r"), "Nouveau dossier", pris, sizeof(pris)), 0);
	EGAL_TEXTE(pris, "Nouveau dossier");
	EGAL_ENTIER(zf_nouveau_dossier(sous("maison/r"), "Nouveau dossier", pris, sizeof(pris)), 0);
	EGAL_TEXTE(pris, "Nouveau dossier (2)");
	EGAL_ENTIER(zf_nouveau_dossier(sous("maison/r"), "Nouveau dossier", pris, sizeof(pris)), 0);
	EGAL_TEXTE(pris, "Nouveau dossier (3)");
	VRAI(existe("maison/r/Nouveau dossier (3)"));
	EGAL_ENTIER(zf_nouveau_dossier(sous("maison/absent"), "x", pris, sizeof(pris)), ENOENT);
	EGAL_ENTIER(zf_nouveau_dossier("/sys", "x", pris, sizeof(pris)), EPERM);
}

static void arbre_source(void) {
	fais_dossier("maison/src");
	fais_fichier("maison/src/un.txt", "un");
	fais_fichier("maison/src/deux.txt", "deux deux");
	fais_dossier("maison/src/sous");
	fais_fichier("maison/src/sous/trois.txt", "trois");
	fais_dossier("maison/src/sous/vide");
	if (symlink("un.txt", sous("maison/src/lien")) < 0) perror("symlink");
	chmod(sous("maison/src/deux.txt"), 0640);
	struct utimbuf u = { 1000000, 1000000 };
	utime(sous("maison/src/deux.txt"), &u);
}

static void copie(void) {
	struct zf_bilan b;
	arbre_source();
	fais_dossier("maison/dst");

	/* un dossier entier : contenu, droits, dates, lien gardé comme lien */
	EGAL_ENTIER(lance1(ZF_OP_COPIE, sous("maison/src"), sous("maison/dst")), 0);
	EGAL_ENTIER(attend(&b, ZF_C_DEMANDE, false), 0);
	EGAL_ENTIER(b.faits, 1);
	EGAL_ENTIER(b.erreurs, 0);
	VRAI(!b.annulee);
	EGAL_TEXTE(contenu_de("maison/dst/src/un.txt"), "un");
	EGAL_TEXTE(contenu_de("maison/dst/src/sous/trois.txt"), "trois");
	VRAI(existe("maison/dst/src/sous/vide"));
	struct stat st;
	VRAI(lstat(sous("maison/dst/src/lien"), &st) == 0 && S_ISLNK(st.st_mode));
	VRAI(stat(sous("maison/dst/src/deux.txt"), &st) == 0);
	EGAL_ENTIER(st.st_mode & 07777, 0640);
	EGAL_ENTIER(st.st_mtime, 1000000);
	EGAL_ENTIER(restes_part("maison/dst/src"), 0);
	VRAI(existe("maison/src/un.txt"));	/* la source reste */

	/* conflit : remplacer */
	fais_fichier("maison/c1.txt", "neuf");
	fais_fichier("maison/dst/c1.txt", "ancien");
	lance1(ZF_OP_COPIE, sous("maison/c1.txt"), sous("maison/dst"));
	EGAL_ENTIER(attend(&b, ZF_C_REMPLACE, false), 1);
	EGAL_TEXTE(contenu_de("maison/dst/c1.txt"), "neuf");
	EGAL_ENTIER(b.faits, 1);

	/* conflit : garder les deux */
	fais_fichier("maison/c1.txt", "troisième");
	lance1(ZF_OP_COPIE, sous("maison/c1.txt"), sous("maison/dst"));
	EGAL_ENTIER(attend(&b, ZF_C_GARDE_LES_DEUX, false), 1);
	EGAL_TEXTE(contenu_de("maison/dst/c1.txt"), "neuf");
	EGAL_TEXTE(contenu_de("maison/dst/c1 (2).txt"), "troisième");

	/* conflit : passer */
	lance1(ZF_OP_COPIE, sous("maison/c1.txt"), sous("maison/dst"));
	EGAL_ENTIER(attend(&b, ZF_C_PASSE, false), 1);
	EGAL_ENTIER(b.faits, 0);
	EGAL_ENTIER(b.passes, 1);
	EGAL_ENTIER(b.erreurs, 0);
	EGAL_TEXTE(contenu_de("maison/dst/c1.txt"), "neuf");

	/* dossier sur dossier : fusion ; « faire de même pour la suite » ne
	 * demande qu'une fois pour les deux fichiers en conflit */
	fais_fichier("maison/src/un.txt", "UN");
	fais_fichier("maison/src/deux.txt", "DEUX");
	fais_fichier("maison/src/quatre.txt", "quatre");
	fais_fichier("maison/dst/src/reste.txt", "reste");
	lance1(ZF_OP_COPIE, sous("maison/src"), sous("maison/dst"));
	int conflits = attend(&b, ZF_C_REMPLACE, true);
	EGAL_ENTIER(conflits, 1);
	EGAL_TEXTE(contenu_de("maison/dst/src/un.txt"), "UN");
	EGAL_TEXTE(contenu_de("maison/dst/src/deux.txt"), "DEUX");
	EGAL_TEXTE(contenu_de("maison/dst/src/quatre.txt"), "quatre");
	EGAL_TEXTE(contenu_de("maison/dst/src/reste.txt"), "reste");
	EGAL_TEXTE(contenu_de("maison/dst/src/sous/trois.txt"), "trois");
	EGAL_ENTIER(b.erreurs, 0);

	/* copier dans son propre dossier : les deux sont gardés, sans question */
	lance1(ZF_OP_COPIE, sous("maison/c1.txt"), sous("maison"));
	EGAL_ENTIER(attend(&b, ZF_C_DEMANDE, false), 0);
	EGAL_TEXTE(contenu_de("maison/c1 (2).txt"), "troisième");

	/* un dossier dans lui-même : refusé */
	lance1(ZF_OP_COPIE, sous("maison/src"), sous("maison/src/sous"));
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.erreurs, 1);
	EGAL_ENTIER(b.premier_errno, EINVAL);
	VRAI(!existe("maison/src/sous/src"));

	/* source absente, et plusieurs sources d'un coup */
	fais_dossier("maison/dst2");
	const char *plusieurs[3] = { sous("maison/src/un.txt"), sous("maison/absent"), sous("maison/src/quatre.txt") };
	zf_ops_lance(ops, ZF_OP_COPIE, plusieurs, 3, sous("maison/dst2"));
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.elements, 3);
	EGAL_ENTIER(b.faits, 2);
	EGAL_ENTIER(b.erreurs, 1);
	EGAL_ENTIER(b.premier_errno, ENOENT);
	EGAL_TEXTE(b.premier_chemin, sous("maison/absent"));
	VRAI(existe("maison/dst2/un.txt") && existe("maison/dst2/quatre.txt"));

	/* demandes refusées d'emblée */
	EGAL_ENTIER(lance1(ZF_OP_COPIE, sous("maison/c1.txt"), NULL), EINVAL);
	EGAL_ENTIER(lance1(ZF_OP_SUPPRIME, sous("maison/c1.txt"), sous("maison")), EINVAL);
	EGAL_ENTIER(zf_ops_lance(ops, ZF_OP_SUPPRIME, NULL, 0, NULL), EINVAL);

	/* jamais vers un pseudo-système, ni depuis */
	lance1(ZF_OP_COPIE, sous("maison/c1.txt"), "/dev");
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	lance1(ZF_OP_COPIE, "/proc/version", sous("maison/dst2"));
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	VRAI(!existe("maison/dst2/version"));
}

static void duplique(void) {
	struct zf_bilan b;
	lance1(ZF_OP_DUPLIQUE, sous("maison/src/un.txt"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_TEXTE(contenu_de("maison/src/un (2).txt"), "UN");
	lance1(ZF_OP_DUPLIQUE, sous("maison/src/un.txt"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_TEXTE(contenu_de("maison/src/un (3).txt"), "UN");
	lance1(ZF_OP_DUPLIQUE, sous("maison/src/sous"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.faits, 1);
	EGAL_TEXTE(contenu_de("maison/src/sous (2)/trois.txt"), "trois");
}

static void deplacement(void) {
	struct zf_bilan b;
	fais_dossier("maison/m");
	fais_dossier("maison/m/arrivee");
	fais_fichier("maison/m/f.txt", "f");
	fais_dossier("maison/m/d");
	fais_fichier("maison/m/d/x.txt", "x");
	fais_fichier("maison/m/d/y.txt", "y");

	lance1(ZF_OP_DEPLACE, sous("maison/m/f.txt"), sous("maison/m/arrivee"));
	EGAL_ENTIER(attend(&b, ZF_C_DEMANDE, false), 0);
	EGAL_ENTIER(b.faits, 1);
	VRAI(!existe("maison/m/f.txt"));
	EGAL_TEXTE(contenu_de("maison/m/arrivee/f.txt"), "f");

	/* déjà là : rien à faire, pas de conflit avec soi-même */
	lance1(ZF_OP_DEPLACE, sous("maison/m/arrivee/f.txt"), sous("maison/m/arrivee"));
	EGAL_ENTIER(attend(&b, ZF_C_DEMANDE, false), 0);
	EGAL_ENTIER(b.faits, 1);
	EGAL_TEXTE(contenu_de("maison/m/arrivee/f.txt"), "f");

	/* conflit de fichier : garder les deux */
	fais_fichier("maison/m/f.txt", "second");
	lance1(ZF_OP_DEPLACE, sous("maison/m/f.txt"), sous("maison/m/arrivee"));
	EGAL_ENTIER(attend(&b, ZF_C_GARDE_LES_DEUX, false), 1);
	EGAL_TEXTE(contenu_de("maison/m/arrivee/f (2).txt"), "second");
	VRAI(!existe("maison/m/f.txt"));

	/* dossier sur dossier : fusion ; un conflit passé laisse la source en place */
	fais_dossier("maison/m/arrivee/d");
	fais_fichier("maison/m/arrivee/d/x.txt", "déjà");
	fais_fichier("maison/m/arrivee/d/z.txt", "z");
	lance1(ZF_OP_DEPLACE, sous("maison/m/d"), sous("maison/m/arrivee"));
	EGAL_ENTIER(attend(&b, ZF_C_PASSE, false), 1);
	EGAL_ENTIER(b.faits, 0);
	EGAL_ENTIER(b.passes, 1);
	EGAL_TEXTE(contenu_de("maison/m/arrivee/d/x.txt"), "déjà");
	EGAL_TEXTE(contenu_de("maison/m/arrivee/d/y.txt"), "y");
	EGAL_TEXTE(contenu_de("maison/m/d/x.txt"), "x");	/* le passé reste à la source */
	VRAI(!existe("maison/m/d/y.txt"));
	/* seconde fois, en remplaçant : la source disparaît */
	lance1(ZF_OP_DEPLACE, sous("maison/m/d"), sous("maison/m/arrivee"));
	EGAL_ENTIER(attend(&b, ZF_C_REMPLACE, false), 1);
	EGAL_ENTIER(b.faits, 1);
	EGAL_TEXTE(contenu_de("maison/m/arrivee/d/x.txt"), "x");
	VRAI(!existe("maison/m/d"));

	/* dans lui-même, dossier protégé */
	fais_dossier("maison/m/arrivee/d/dedans");
	lance1(ZF_OP_DEPLACE, sous("maison/m/arrivee"), sous("maison/m/arrivee/d/dedans"));
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EINVAL);
	VRAI(existe("maison/m/arrivee/d"));
	lance1(ZF_OP_DEPLACE, sous("maison"), sous("maison/m/arrivee"));
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
}

/* Un lien vers /dev ne sert pas de porte : la garde résout les liens. */
static void garde_par_lien(void) {
	struct zf_bilan b;
	char pris[64];
	if (symlink("/dev", sous("maison/porte")) < 0) perror("symlink");
	fais_fichier("maison/voyage.txt", "loin");
	lance1(ZF_OP_COPIE, sous("maison/voyage.txt"), sous("maison/porte"));
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	lance1(ZF_OP_DEPLACE, sous("maison/voyage.txt"), sous("maison/porte/shm"));
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	lance1(ZF_OP_SUPPRIME, sous("maison/porte/null"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	EGAL_ENTIER(zf_nouveau_dossier(sous("maison/porte"), "x", pris, sizeof(pris)), EPERM);
	EGAL_ENTIER(zf_renomme(sous("maison/porte/null"), "zero"), EPERM);
	VRAI(existe("maison/voyage.txt"));
	/* le lien lui-même reste un fichier ordinaire du dossier personnel :
	 * on peut le retirer, /dev n'est pas touché */
	unlink(sous("maison/porte"));
	VRAI(existe("maison/voyage.txt"));
}

/* Revue du shell 24 (vague 2) : les défauts qu'elle a montrés, corrigés. */
static void revue_s24(void) {
	struct zf_bilan b;
	/* 1 : un lien vers le dossier personnel ne rend pas Documents supprimable */
	fais_dossier("maison/Documents");
	fais_fichier("maison/Documents/precieux.txt", "garde");
	if (symlink(sous("maison"), sous("maison/raccourci")) < 0) perror("symlink");
	lance1(ZF_OP_SUPPRIME, sous("maison/raccourci/Documents"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	EGAL_TEXTE(contenu_de("maison/Documents/precieux.txt"), "garde");
	lance1(ZF_OP_DEPLACE, sous("maison/raccourci/Documents"), sous("maison/ailleurs"));
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	VRAI(existe("maison/Documents/precieux.txt"));
	/* 4 : « .. » non plus */
	fais_dossier("maison/x");
	lance1(ZF_OP_SUPPRIME, sous("maison/x/../Documents"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	VRAI(existe("maison/Documents/precieux.txt"));
	/* le lien lui-même reste supprimable, comme lien : rien derrière ne part */
	lance1(ZF_OP_SUPPRIME, sous("maison/raccourci"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.erreurs, 0);
	VRAI(!existe("maison/raccourci") && existe("maison/Documents/precieux.txt"));

	/* 3 : remplacer un fichier par un lien passe par un nom temporaire */
	fais_dossier("maison/l-src");
	fais_dossier("maison/l-dst");
	if (symlink("cible-quelconque", sous("maison/l-src/lien")) < 0) perror("symlink");
	fais_fichier("maison/l-dst/lien", "fichier");
	lance1(ZF_OP_COPIE, sous("maison/l-src/lien"), sous("maison/l-dst"));
	attend(&b, ZF_C_REMPLACE, false);
	char vers[64] = "";
	ssize_t n = readlink(sous("maison/l-dst/lien"), vers, sizeof(vers) - 1);
	VRAI(n > 0);
	if (n > 0) vers[n] = 0;
	EGAL_TEXTE(vers, "cible-quelconque");
	EGAL_ENTIER(restes_part("maison/l-dst"), 0);

	/* 6 : un « .part » de plus d'un jour est ramassé ; un récent reste */
	fais_dossier("maison/p-dst");
	fais_fichier("maison/p-dst/.zf-1-1.part", "vieux");
	fais_fichier("maison/p-dst/.zf-2-2.part", "recent");
	struct timespec vieux[2] = { { time(NULL) - 3 * 86400, 0 }, { time(NULL) - 3 * 86400, 0 } };
	utimensat(AT_FDCWD, sous("maison/p-dst/.zf-1-1.part"), vieux, 0);
	fais_fichier("maison/p-src.txt", "p");
	lance1(ZF_OP_COPIE, sous("maison/p-src.txt"), sous("maison/p-dst"));
	attend(&b, ZF_C_DEMANDE, false);
	VRAI(!existe("maison/p-dst/.zf-1-1.part"));
	VRAI(existe("maison/p-dst/.zf-2-2.part"));
	VRAI(existe("maison/p-dst/p-src.txt"));
}

/* Déplacement vers un autre système de fichiers : copie, contrôle, retrait.
 * $XDG_RUNTIME_DIR (ou /run/user/<uid>) est un tmpfs distinct de /tmp sur le
 * poste ; sans lui, le test est sauté et le dit. */
static void autre_systeme(void) {
	char ailleurs[256];
	const char *run = getenv("XDG_RUNTIME_DIR");
	if (run && run[0] == '/') snprintf(ailleurs, sizeof(ailleurs), "%s/zf-essai-XXXXXX", run);
	else snprintf(ailleurs, sizeof(ailleurs), "/run/user/%ld/zf-essai-XXXXXX", (long)getuid());
	char *barre = strrchr(ailleurs, '/');
	struct stat a, b_;
	*barre = 0;
	bool ok = stat(ailleurs, &a) == 0 && stat(racine, &b_) == 0 && a.st_dev != b_.st_dev;
	*barre = '/';
	if (!ok || !mkdtemp(ailleurs)) {
		printf("test-ops : pas de second système de fichiers, déplacement EXDEV sauté\n");
		return;
	}
	struct zf_bilan b;
	if (symlink(ailleurs, sous("maison/pont")) < 0) perror("symlink");
	fais_dossier("maison/valise");
	fais_fichier("maison/valise/a", "aaa");
	fais_dossier("maison/valise/poche");
	fais_fichier("maison/valise/poche/b", "bb");
	const char *sources[2] = { sous("maison/voyage.txt"), sous("maison/valise") };
	zf_ops_lance(ops, ZF_OP_DEPLACE, sources, 2, sous("maison/pont"));
	EGAL_ENTIER(attend(&b, ZF_C_DEMANDE, false), 0);
	EGAL_ENTIER(b.faits, 2);
	EGAL_ENTIER(b.erreurs, 0);
	VRAI(!existe("maison/voyage.txt"));
	VRAI(!existe("maison/valise"));
	EGAL_TEXTE(contenu_de("maison/pont/voyage.txt"), "loin");
	EGAL_TEXTE(contenu_de("maison/pont/valise/poche/b"), "bb");

	/* ménage du dossier créé hors de la racine du test : chemin sorti de mkdtemp */
	char *garde = strdup(racine);
	snprintf(racine, sizeof(racine), "%s", ailleurs);
	racine_retire();
	snprintf(racine, sizeof(racine), "%s", garde);
	free(garde);
}

static void corbeille_et_suppression(void) {
	struct zf_bilan b;
	fais_dossier("maison/j");
	fais_fichier("maison/j/a", "a");
	fais_fichier("maison/j/b", "b");
	fais_dossier("maison/j/d");
	fais_fichier("maison/j/d/c", "c");

	const char *deux[2] = { sous("maison/j/a"), sous("maison/j/d") };
	zf_ops_lance(ops, ZF_OP_CORBEILLE, deux, 2, NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.faits, 2);
	VRAI(!existe("maison/j/a") && !existe("maison/j/d"));
	EGAL_TEXTE(contenu_de("maison/.local/share/Trash/files/d/c"), "c");

	lance1(ZF_OP_SUPPRIME, sous("maison/j/b"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.faits, 1);
	VRAI(!existe("maison/j/b"));
	VRAI(!existe("maison/.local/share/Trash/files/b"));

	/* jamais le dossier personnel ni un dossier XDG */
	fais_dossier("maison/Documents");
	lance1(ZF_OP_SUPPRIME, sous("maison/Documents"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	lance1(ZF_OP_CORBEILLE, sous("maison"), NULL);
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.premier_errno, EPERM);
	VRAI(existe("maison/Documents") && existe("maison/j"));
}

/* Annulation au milieu d'une grosse copie : pas de fichier tronqué sous le
 * bon nom, pas de temporaire laissé, ce qui est fini reste. */
static void annulation(void) {
	struct zf_bilan b;
	struct zf_avance a;
	fais_dossier("maison/lourd");
	fais_dossier("maison/lourd-dst");
	fais_fichier("maison/lourd/0-petit", "petit");
	/* 96 Mio creux : longs à copier, sans rien coûter à créer */
	for (int i = 1; i <= 3; i++) {
		char rel[64];
		snprintf(rel, sizeof(rel), "maison/lourd/%d-gros", i);
		int fd = open(sous(rel), O_WRONLY | O_CREAT, 0644);
		if (fd < 0 || ftruncate(fd, 32 << 20) < 0) perror(rel);
		if (fd >= 0) close(fd);
	}
	lance1(ZF_OP_COPIE, sous("maison/lourd"), sous("maison/lourd-dst"));
	/* une seconde opération attend derrière : elle doit tourner malgré l'annulation */
	lance1(ZF_OP_DUPLIQUE, sous("maison/c1.txt"), NULL);
	bool vu_active = false, vu_attente = false;
	for (int tours = 0; tours < 2000; tours++) {
		struct pollfd p = { zf_ops_fd(ops), POLLIN, 0 };
		poll(&p, 1, 5);
		zf_ops_etat(ops, &a);
		if (a.active && a.op == ZF_OP_COPIE) {
			vu_active = true;
			if (a.en_attente == 1) vu_attente = true;
			zf_ops_annule(ops);
			break;
		}
		if (a.finies > vues) break;	/* trop rapide pour être annulée */
	}
	attend(&b, ZF_C_DEMANDE, false);
	if (vu_active && b.annulee) {
		VRAI(vu_attente);
		EGAL_ENTIER(b.faits, 0);
		EGAL_ENTIER(b.erreurs, 0);
		EGAL_ENTIER(restes_part("maison/lourd-dst/lourd"), 0);
		/* tout fichier présent à l'arrivée est entier */
		struct stat st;
		for (int i = 1; i <= 3; i++) {
			char rel[64];
			snprintf(rel, sizeof(rel), "maison/lourd-dst/lourd/%d-gros", i);
			if (stat(sous(rel), &st) == 0) EGAL_ENTIER(st.st_size, 32 << 20);
		}
	} else printf("test-ops : copie finie avant l'annulation, contrôle d'annulation sauté\n");
	/* l'opération suivante a bien tourné, non annulée */
	attend(&b, ZF_C_DEMANDE, false);
	EGAL_ENTIER(b.op, ZF_OP_DUPLIQUE);
	VRAI(!b.annulee);
	EGAL_ENTIER(b.faits, 1);

	/* au repos, le descripteur ne dit plus rien */
	zf_ops_etat(ops, &a);
	struct pollfd p = { zf_ops_fd(ops), POLLIN, 0 };
	EGAL_ENTIER(poll(&p, 1, 100), 0);
	VRAI(!a.active);
	EGAL_ENTIER(a.en_attente, 0);
}

int main(void) {
	racine_cree();
	fais_dossier("maison");
	setenv("HOME", sous("maison"), 1);
	unsetenv("XDG_DATA_HOME");
	unsetenv("XDG_CONFIG_HOME");
	immediat();
	ops = zf_ops_cree();
	VRAI(ops != NULL);
	if (ops) {
		copie();
		duplique();
		deplacement();
		garde_par_lien();
		revue_s24();
		autre_systeme();
		corbeille_et_suppression();
		annulation();
		/* destruction pendant qu'une opération tourne */
		lance1(ZF_OP_COPIE, sous("maison/lourd"), sous("maison/dst2"));
		zf_ops_detruit(ops);
	}
	racine_retire();
	return bilan("test-ops");
}
