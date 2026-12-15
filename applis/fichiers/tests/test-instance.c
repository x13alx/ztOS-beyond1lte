// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers, tests : instance unique (remise du chemin, socket abandonnée
// reprise, refus) et mesure d'un dossier (comptes, illisibles, annulation).
#include "essai.h"
#include "../zf-instance.h"

#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>

#define SOCK "ztfiles-test.sock"

static void instance(void) {
	char recu[ZF_CHEMIN_MAX];
	/* pas de dossier d'exécution : on tourne seul */
	unsetenv("XDG_RUNTIME_DIR");
	EGAL_ENTIER(zf_instance_prend(SOCK, "/x"), ZF_INSTANCE_SEULE);
	fais_dossier("run");
	chmod(sous("run"), 0700);
	setenv("XDG_RUNTIME_DIR", sous("run"), 1);
	EGAL_ENTIER(zf_instance_prend("a/b", "/x"), ZF_INSTANCE_SEULE);	/* nom avec « / » */

	int fd = zf_instance_prend(SOCK, NULL);
	VRAI(fd >= 0);
	struct stat st;
	VRAI(lstat(sous("run/" SOCK), &st) == 0 && S_ISSOCK(st.st_mode));
	VRAI(lstat(sous("run/" SOCK), &st) == 0 && (st.st_mode & 0077) == 0);	/* à l'utilisateur seul */
	/* rien n'attend : lire ne bloque pas */
	VRAI(!zf_instance_lit(fd, recu, sizeof(recu)));

	/* une seconde instance remet son chemin et doit sortir */
	EGAL_ENTIER(zf_instance_prend(SOCK, "/home/u/Documents/Impôts"), ZF_INSTANCE_REMISE);
	struct pollfd p = { fd, POLLIN, 0 };
	EGAL_ENTIER(poll(&p, 1, 1000), 1);
	VRAI(zf_instance_lit(fd, recu, sizeof(recu)));
	EGAL_TEXTE(recu, "/home/u/Documents/Impôts");
	/* sans chemin : « montre-toi » */
	EGAL_ENTIER(zf_instance_prend(SOCK, NULL), ZF_INSTANCE_REMISE);
	VRAI(zf_instance_lit(fd, recu, sizeof(recu)));
	EGAL_TEXTE(recu, "");
	/* un chemin relatif est refusé à la lecture */
	EGAL_ENTIER(zf_instance_prend(SOCK, "relatif"), ZF_INSTANCE_REMISE);
	VRAI(!zf_instance_lit(fd, recu, sizeof(recu)));
	/* trop long pour le tampon : refusé, rien de tronqué */
	EGAL_ENTIER(zf_instance_prend(SOCK, "/un/chemin/trop/long"), ZF_INSTANCE_REMISE);
	char petit[8];
	VRAI(!zf_instance_lit(fd, petit, sizeof(petit)));
	EGAL_TEXTE(petit, "");

	/* à la sortie : la socket disparaît ; la suivante reprend la place */
	zf_instance_rend(fd, SOCK);
	VRAI(lstat(sous("run/" SOCK), &st) < 0);
	fd = zf_instance_prend(SOCK, NULL);
	VRAI(fd >= 0);
	close(fd);	/* mort sans rendre : la socket reste, personne n'écoute */
	VRAI(lstat(sous("run/" SOCK), &st) == 0);
	fd = zf_instance_prend(SOCK, "/y");
	VRAI(fd >= 0);	/* reprise */
	zf_instance_rend(fd, SOCK);

	/* un fichier ordinaire à la place de la socket : pas touché */
	fais_fichier("run/" SOCK, "pas une socket");
	EGAL_ENTIER(zf_instance_prend(SOCK, "/z"), ZF_INSTANCE_SEULE);
	EGAL_TEXTE(contenu_de("run/" SOCK), "pas une socket");
	unlink(sous("run/" SOCK));
}

/* Attend la fin de la mesure (5 s au plus) ; rend le dernier résultat. */
static struct zf_mesure_resultat attend(struct zf_mesure *m) {
	struct zf_mesure_resultat r = { 0 };
	for (int i = 0; i < 500 && !r.fini; i++) {
		struct pollfd p = { zf_mesure_fd(m), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) zf_mesure_recolte(m, &r);
	}
	VRAI(r.fini);
	return r;
}

static void mesure(void) {
	fais_dossier("m/a/b");
	fais_fichier("m/un", "12345");
	fais_fichier("m/a/deux", "123");
	fais_fichier("m/a/b/trois", "1");
	if (symlink("/etc", sous("m/lien")) < 0) perror("symlink");	/* pas suivi */
	fais_dossier("m/ferme/dedans");
	fais_fichier("m/ferme/dedans/cache", "123456789");
	chmod(sous("m/ferme"), 0);

	struct zf_mesure *m = zf_mesure_cree();
	VRAI(m != NULL);
	if (!m) return;
	zf_mesure_lance(m, sous("m"));
	struct zf_mesure_resultat r = attend(m);
	/* root lit le dossier fermé (chroot de l'image, unshare -r) : il compte
	 * alors son contenu au lieu d'un illisible */
	bool root = geteuid() == 0;
	EGAL_ENTIER(r.fichiers, root ? 4 : 3);
	EGAL_ENTIER(r.octets, root ? 18 : 9);
	EGAL_ENTIER(r.dossiers, root ? 4 : 3);	/* a, a/b, ferme (et ferme/dedans en root) */
	EGAL_ENTIER(r.liens, 1);
	EGAL_ENTIER(r.illisibles, root ? 0 : 1);	/* ferme */
	VRAI(r.disque > 0);
	chmod(sous("m/ferme"), 0755);

	/* un fichier seul ; un chemin absent */
	zf_mesure_lance(m, sous("m/un"));
	r = attend(m);
	EGAL_ENTIER(r.fichiers, 1);
	EGAL_ENTIER(r.octets, 5);
	zf_mesure_lance(m, sous("absent"));
	r = attend(m);
	EGAL_ENTIER(r.fichiers + r.dossiers, 0);

	/* annulation : une mesure longue, puis une courte ; seule la courte compte */
	fais_dossier("gros");
	char rel[64];
	for (int i = 0; i < 300; i++) {
		snprintf(rel, sizeof(rel), "gros/d%03d", i);
		fais_dossier(rel);
		for (int j = 0; j < 10; j++) {
			snprintf(rel, sizeof(rel), "gros/d%03d/f%d", i, j);
			fais_fichier(rel, "x");
		}
	}
	zf_mesure_lance(m, sous("gros"));
	zf_mesure_lance(m, sous("m/a"));
	r = attend(m);
	EGAL_ENTIER(r.fichiers, 2);
	EGAL_ENTIER(r.dossiers, 1);
	/* la grosse, jusqu'au bout */
	zf_mesure_lance(m, sous("gros"));
	r = attend(m);
	EGAL_ENTIER(r.fichiers, 3000);
	EGAL_ENTIER(r.dossiers, 300);
	EGAL_ENTIER(r.octets, 3000);

	/* arrêt : plus rien à récolter */
	zf_mesure_lance(m, sous("gros"));
	zf_mesure_arrete(m);
	struct timespec t = { 0, 100 * 1000 * 1000 };
	nanosleep(&t, NULL);
	VRAI(!zf_mesure_recolte(m, &r));
	/* destruction pendant une mesure */
	zf_mesure_lance(m, sous("gros"));
	zf_mesure_detruit(m);
}

int main(void) {
	racine_cree();
	instance();
	mesure();
	racine_retire();
	return bilan("test-instance");
}
