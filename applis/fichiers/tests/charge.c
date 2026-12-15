// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers, essai de charge (suite 1, point 1). Pas un test de chaque
// passage : lancé à la main par tests/charge.sh, il écrit des mesures.
//   1. un dossier de 20 000 entrées : lecture (directe et par le fil de
//      lecture), tri par nom, date, taille et type, rafale de 1 000
//      créations vue par la veille, mémoire ;
//   2. une copie de 5 Go factices (cinq fichiers de 1 Gio creux) annulée
//      vers 40 %, puis reprise (les fichiers déjà là sont passés) :
//      temps, débit, rien de tronqué sous le vrai nom, tailles finales.
// Le dossier de travail est créé sous $CHARGE_DIR (défaut : le dossier
// personnel) et retiré à la fin par zf_supprime_arbre.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "../zf-dossier.h"
#include "../zf-ops.h"
#include "../zf-supprime.h"

#define N_ENTREES 20000
#define GIO (1024LL * 1024 * 1024)

static char base[4096];
static int ko;

static double maintenant(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

/* Mémoire résidente du processus, en Kio. */
static long rss_kio(void) {
	FILE *f = fopen("/proc/self/statm", "r");
	long pages = 0, res = 0;
	if (f) {
		if (fscanf(f, "%ld %ld", &pages, &res) != 2) res = 0;
		fclose(f);
	}
	return res * (sysconf(_SC_PAGESIZE) / 1024);
}

static void verifie(int vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	if (!vrai) ko++;
}

static void chemin(char *sortie, size_t n, const char *rel) {
	snprintf(sortie, n, "%s/%s", base, rel);
}

/* ---- 1. le grand dossier ---- */

static void grand_dossier(void) {
	char d[4200], f[4300];
	chemin(d, sizeof(d), "grand");
	mkdir(d, 0755);
	double t0 = maintenant();
	for (int i = 0; i < N_ENTREES; i++) {
		/* des noms comme un téléphone en a : photos, documents, dossiers */
		if (i % 50 == 0) snprintf(f, sizeof(f), "%s/Dossier %d", d, i);
		else if (i % 3 == 0) snprintf(f, sizeof(f), "%s/IMG_%05d.jpg", d, i);
		else if (i % 3 == 1) snprintf(f, sizeof(f), "%s/Résumé %d.pdf", d, i);
		else snprintf(f, sizeof(f), "%s/note-%d.txt", d, i);
		if (i % 50 == 0) mkdir(f, 0755);
		else {
			int fd = open(f, O_WRONLY | O_CREAT | O_TRUNC, 0644);
			if (fd >= 0) {
				if (ftruncate(fd, (off_t)(i % 997) * 1024) < 0) ko++;
				close(fd);
			}
		}
	}
	printf("MESURE création de %d entrées : %.2f s\n", N_ENTREES, maintenant() - t0);

	long rss0 = rss_kio();
	struct zf_dossier dos;
	zf_dossier_init(&dos);
	t0 = maintenant();
	enum zf_etat e = zf_dossier_lis(&dos, d);
	double t_lecture = maintenant() - t0;
	verifie(e == ZF_PRET && dos.n_montrees == N_ENTREES, "lecture directe : 20 000 entrées");
	printf("MESURE lecture directe (getdents64, fstatat, tri par nom) : %.3f s\n", t_lecture);
	printf("MESURE mémoire du modèle : %ld Kio (%.1f octets par entrée)\n", rss_kio() - rss0,
		(rss_kio() - rss0) * 1024.0 / N_ENTREES);

	static const char *noms[] = { "nom", "date", "taille", "type" };
	for (int tri = 0; tri < 4; tri++) {
		dos.tri = (enum zf_tri)tri;
		t0 = maintenant();
		zf_dossier_trie(&dos);
		printf("MESURE tri par %s : %.3f s\n", noms[tri], maintenant() - t0);
	}
	dos.tri = ZF_TRI_NOM;
	zf_dossier_trie(&dos);
	const struct zf_entree *premier = zf_dossier_ligne(&dos, 0);
	verifie(premier && premier->genre == ZF_DOSSIER, "dossiers d'abord");

	/* par le fil de lecture : premier lot, puis fin */
	struct zf_dossier asy;
	zf_dossier_init(&asy);
	struct zf_chargeur *c = zf_chargeur_cree();
	t0 = maintenant();
	zf_chargeur_demande(c, &asy, d);
	double premier_lot = -1;
	while (asy.etat == ZF_CHARGEMENT && maintenant() - t0 < 30) {
		struct pollfd p = { zf_chargeur_fd(c), POLLIN, 0 };
		if (poll(&p, 1, 5) > 0 && zf_chargeur_recolte(c, &asy) && premier_lot < 0 && asy.n_montrees > 0)
			premier_lot = maintenant() - t0;
	}
	double t_asy = maintenant() - t0;
	verifie(asy.etat == ZF_PRET && asy.n_montrees == N_ENTREES, "fil de lecture : 20 000 entrées");
	printf("MESURE fil de lecture : premier lot à l'écran après %.3f s, tout en %.3f s\n", premier_lot, t_asy);
	zf_chargeur_detruit(c);

	/* rafale de 1 000 créations : la veille regroupe */
	struct zf_veille v;
	zf_veille_init(&v);
	zf_veille_pose(&v, d);
	t0 = maintenant();
	for (int i = 0; i < 1000; i++) {
		snprintf(f, sizeof(f), "%s/rafale-%04d.txt", d, i);
		int fd = open(f, O_WRONLY | O_CREAT, 0644);
		if (fd >= 0) close(fd);
	}
	int tours = 0;
	enum zf_veille_effet effet = ZF_V_RIEN, dernier = ZF_V_RIEN;
	for (int i = 0; i < 50; i++) {
		struct pollfd p = { v.fd, POLLIN, 0 };
		if (poll(&p, 1, 20) <= 0) break;
		effet = zf_veille_traite(&v, &dos);
		if (effet != ZF_V_RIEN) dernier = effet;
		tours++;
	}
	if (dernier == ZF_V_RELIRE) zf_dossier_lis(&dos, d);
	printf("MESURE rafale de 1 000 créations : %d passage(s) de la veille, %s, %.3f s\n", tours,
		dernier == ZF_V_RELIRE ? "relu en entier" : "corrigé entrée par entrée", maintenant() - t0);
	verifie(dos.n_montrees == N_ENTREES + 1000, "après la rafale : 21 000 entrées");
	zf_veille_ferme(&v);
	zf_dossier_libere(&dos);
	zf_dossier_libere(&asy);
}

/* ---- 2. la copie de 5 Go, annulée puis reprise ---- */

static struct zf_ops *ops;
static unsigned vues;

static struct zf_bilan attend(enum zf_conflit choix, double annuler_a, int *pour_cent_vu) {
	struct zf_avance a;
	struct zf_bilan b = { 0 };
	double t0 = maintenant();
	bool annule = false;
	for (;;) {
		struct pollfd p = { zf_ops_fd(ops), POLLIN, 0 };
		poll(&p, 1, 50);
		zf_ops_etat(ops, &a);
		if (a.active && pour_cent_vu) *pour_cent_vu = a.pour_cent;
		if (!annule && annuler_a > 0 && a.active && a.pour_cent >= annuler_a) {
			zf_ops_annule(ops);
			annule = true;
		}
		if (a.conflit) {
			zf_ops_repond(ops, choix, true);
			continue;
		}
		if (a.finies > vues) {
			vues++;
			return a.dernier;
		}
		if (maintenant() - t0 > 600) {
			verifie(0, "copie finie en moins de 10 min");
			return b;
		}
	}
}

static int restes_part(const char *d) {
	char cmd[4400];
	snprintf(cmd, sizeof(cmd), "ls -A '%s' | grep -c '\\.part$'", d);
	FILE *p = popen(cmd, "r");
	int n = 0;
	if (p) {
		if (fscanf(p, "%d", &n) != 1) n = 0;
		pclose(p);
	}
	return n;
}

static void grosse_copie(void) {
	char src[4200], dst[4200], f[4300], g[4300];
	chemin(src, sizeof(src), "cinq-go");
	chemin(dst, sizeof(dst), "arrivee");
	mkdir(src, 0755);
	mkdir(dst, 0755);
	for (int i = 1; i <= 5; i++) {
		snprintf(f, sizeof(f), "%s/factice-%d.bin", src, i);
		int fd = open(f, O_WRONLY | O_CREAT | O_TRUNC, 0644);
		if (fd < 0 || ftruncate(fd, (off_t)GIO) < 0) ko++;
		if (fd >= 0) close(fd);
	}
	ops = zf_ops_cree();
	const char *sources[] = { src };
	double t0 = maintenant();
	int vu = 0;
	zf_ops_lance(ops, ZF_OP_COPIE, sources, 1, dst);
	struct zf_bilan b = attend(ZF_C_DEMANDE, 40, &vu);
	double t1 = maintenant() - t0;
	printf("MESURE copie annulée à %d %% après %.1f s\n", vu, t1);
	verifie(b.annulee, "la copie est annulée");
	snprintf(g, sizeof(g), "%s/cinq-go", dst);
	verifie(restes_part(g) == 0, "rien sous le vrai nom à moitié : aucun .part laissé");
	int entiers = 0;
	for (int i = 1; i <= 5; i++) {
		struct stat st;
		snprintf(f, sizeof(f), "%s/factice-%d.bin", g, i);
		if (stat(f, &st) == 0) {
			verifie(st.st_size == GIO, "un fichier présent à l'arrivée est entier");
			entiers++;
		}
	}
	printf("MESURE après l'annulation : %d fichier(s) entier(s) sur 5 à l'arrivée\n", entiers);

	/* reprise : la même copie, les fichiers déjà là sont passés */
	t0 = maintenant();
	zf_ops_lance(ops, ZF_OP_COPIE, sources, 1, dst);
	b = attend(ZF_C_PASSE, 0, NULL);
	double t2 = maintenant() - t0;
	int tous = 0;
	for (int i = 1; i <= 5; i++) {
		struct stat st;
		snprintf(f, sizeof(f), "%s/factice-%d.bin", g, i);
		if (stat(f, &st) == 0 && st.st_size == GIO) tous++;
	}
	verifie(tous == 5, "après la reprise : les cinq fichiers entiers");
	verifie(!b.annulee && b.erreurs == 0, "la reprise finit sans erreur");
	printf("MESURE reprise : %.1f s ; %d passé(s) (déjà là), %d fait(s) ; débit total %.0f Mo/s\n", t2,
		b.passes, b.faits, 5.0 * 1024 / (t1 + t2));
	zf_ops_detruit(ops);
}

int main(void) {
	const char *ou = getenv("CHARGE_DIR") ? getenv("CHARGE_DIR") : getenv("HOME");
	snprintf(base, sizeof(base), "%s/s22-charge-XXXXXX", ou ? ou : "/tmp");
	if (!mkdtemp(base)) {
		perror("mkdtemp");
		return 2;
	}
	printf("dossier de travail : (temporaire, retiré à la fin)\n");
	grand_dossier();
	grosse_copie();
	static _Atomic bool jamais;
	double t0 = maintenant();
	int e = strstr(base, "/s22-charge-") ? zf_supprime_arbre(base, &jamais) : EINVAL;
	printf("MESURE retrait du dossier de travail (21 000 entrées et 10 Go) : %.1f s (%s)\n", maintenant() - t0,
		e ? strerror(e) : "fait");
	printf("%s charge (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
