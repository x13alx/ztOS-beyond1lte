// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : la pause à l'appel (étude Musique, question 14).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * zmodemd publie l'état de la ligne dans /run/ztoscorenetworking/status
 * (« call=idle|dialing|ringing|incoming|active », fichier remplacé d'un coup,
 * docs/materiel/contrat-reseau.md). Le démon surveille ce dossier par inotify
 * tant qu'il vit (il ne vit que le temps d'une écoute) : un appel commence
 * pendant la lecture, il met en pause et le retient ; l'appel fini, il reprend,
 * seulement si c'est l'appel qui avait mis en pause et que personne n'a touché
 * à la lecture entre-temps. Le fichier n'est réécrit qu'aux changements (les
 * compteurs de données, au plus toutes les 10 min) : presque aucun réveil.
 *
 * ZMUSIQUE_APPEL_DOSSIER remplace le dossier (bancs).
 */
#include "demon.h"

#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <unistd.h>

static char dossier[PATH_MAX];
static int fd = -1;
static bool en_appel;

static const char *le_dossier(void)
{
	const char *d = getenv("ZMUSIQUE_APPEL_DOSSIER");
	return d && d[0] == '/' ? d : "/run/ztoscorenetworking";
}

bool appel_en_cours(void)
{
	char chemin[PATH_MAX + 16], ligne[256];
	bool oui = false;
	snprintf(chemin, sizeof(chemin), "%s/status", dossier);
	FILE *f = fopen(chemin, "r");
	while (f && fgets(ligne, sizeof(ligne), f)) {
		if (strncmp(ligne, "call=", 5))
			continue;
		ligne[strcspn(ligne, "\r\n")] = 0;
		/* tout ce qui n'est pas « idle » (ni vide) occupe la ligne : composé, sonne, en cours */
		oui = ligne[5] && strcmp(ligne + 5, "idle") != 0;
		break;
	}
	if (f)
		fclose(f);
	return oui;
}

int appel_init(void)
{
	snprintf(dossier, sizeof(dossier), "%s", le_dossier());
	fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	if (fd < 0)
		return -1;
	/* le fichier est remplacé (rename) : IN_MOVED_TO ; écrit sur place : IN_CLOSE_WRITE */
	if (inotify_add_watch(fd, dossier, IN_MOVED_TO | IN_CLOSE_WRITE | IN_CREATE) < 0) {
		fprintf(stderr, "zmusiqued : %s non surveillé (%s) : pas de pause à l'appel\n", dossier, strerror(errno));
		close(fd);
		fd = -1;
		return -1;
	}
	en_appel = appel_en_cours();
	return fd;
}

void appel_lisible(void)
{
	char b[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
	bool le_notre = false;
	ssize_t n;
	while ((n = read(fd, b, sizeof(b))) > 0) {
		for (char *p = b; p < b + n;) {
			struct inotify_event *e = (struct inotify_event *)p;
			if (e->len && !strcmp(e->name, "status"))
				le_notre = true;
			p += sizeof(*e) + e->len;
		}
	}
	if (!le_notre)
		return;
	bool maintenant = appel_en_cours();
	if (maintenant == en_appel)
		return;
	en_appel = maintenant;
	lec_appel(maintenant);
}

void appel_fin(void)
{
	if (fd >= 0)
		close(fd);
	fd = -1;
}
