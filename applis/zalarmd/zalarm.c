// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarm : la ligne de commande de zalarmd (essais au banc, scripts).
 *
 *   zalarm [--socket CHEMIN] COMMANDE [champ=valeur ...]
 *
 *   zalarm status
 *   zalarm set h=7 m=0 jours=31 "libelle=Réveil du matin"
 *   zalarm timer set duree=300 libelle=Pâtes
 *   zalarm timer start id=1
 *   zalarm watch                       (reste ouvert, une ligne par changement)
 *   zalarm replace proprio=ztcalendrier < lignes   (une ligne de champs par échéance)
 *
 * Les mots sans « = » forment la commande ; les autres sont des champs, mis
 * bout à bout avec « | » (les « | » et « % » d'une valeur sont écrits %XX).
 * Sortie : les lignes du service. Code : 0 (ok), 1 (err), 2 (usage, pas de
 * service).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#include "zalarmd.h"

static bool envoie(int fd, const char *s, size_t n)
{
	while (n) {
		ssize_t w = send(fd, s, n, MSG_NOSIGNAL);

		if (w < 0 && errno == EINTR)
			continue;
		if (w <= 0)
			return false;
		s += w;
		n -= (size_t)w;
	}
	return true;
}

int main(int argc, char **argv)
{
	struct sockaddr_un adr = { .sun_family = AF_UNIX };
	const char *runtime = getenv("XDG_RUNTIME_DIR");
	char ligne[4096], recu[8192];
	bool champs = false, veille, remplace;
	size_t n = 0, len = 0;
	int premier = 1, fd, code = 2;

	if (argc > 2 && !strcmp(argv[1], "--socket")) {
		snprintf(adr.sun_path, sizeof(adr.sun_path), "%s", argv[2]);
		premier = 3;
	} else {
		snprintf(adr.sun_path, sizeof(adr.sun_path), "%s/zalarmd.sock", runtime ? runtime : "/tmp");
	}
	if (premier >= argc || strchr(argv[premier], '=')) {
		fprintf(stderr, "usage : zalarm [--socket CHEMIN] COMMANDE [champ=valeur ...]\n");
		return 2;
	}
	veille = !strcmp(argv[premier], "watch");
	remplace = !strcmp(argv[premier], "replace");
	for (int i = premier; i < argc; i++) {
		char *egal = strchr(argv[i], '=');
		size_t reste = sizeof(ligne) - n - 2;

		if (!egal) {
			if (champs) {
				fprintf(stderr, "zalarm : « %s » après un champ\n", argv[i]);
				return 2;
			}
			n += (size_t)snprintf(ligne + n, reste, "%s%s", i > premier ? " " : "", argv[i]);
		} else {
			n += (size_t)snprintf(ligne + n, reste, "%s%.*s=", champs ? "|" : " ",
					      (int)(egal - argv[i]), argv[i]);
			if (n < sizeof(ligne) - 2)
				n += za_echappe(egal + 1, ligne + n, sizeof(ligne) - n - 2);
			champs = true;
		}
		if (n >= sizeof(ligne) - 2) {
			fprintf(stderr, "zalarm : commande trop longue\n");
			return 2;
		}
	}
	ligne[n++] = '\n';

	fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	if (fd < 0 || connect(fd, (struct sockaddr *)&adr, sizeof(adr)) < 0) {
		fprintf(stderr, "zalarm : %s : %s\n", adr.sun_path, strerror(errno));
		return 2;
	}
	if (!envoie(fd, ligne, n))
		return 2;
	if (remplace) {
		while (fgets(ligne, sizeof(ligne), stdin)) {
			size_t l = strlen(ligne);

			if (l && ligne[l - 1] != '\n')
				ligne[l++] = '\n';
			if (l > 1 && !envoie(fd, ligne, l))
				return 2;
		}
		if (!envoie(fd, "fin\n", 4))
			return 2;
	}
	/* jusqu'à « ok » ou « err … » ; « watch » : jusqu'à la fermeture */
	for (;;) {
		ssize_t r = recv(fd, recu + len, sizeof(recu) - 1 - len, 0);
		char *debut = recu, *fin;

		if (r < 0 && errno == EINTR)
			continue;
		if (r <= 0)
			break;
		len += (size_t)r;
		recu[len] = 0;
		while ((fin = strchr(debut, '\n'))) {
			*fin = 0;
			puts(debut);
			if (code == 2 || !veille) {
				if (!strcmp(debut, "ok"))
					code = 0;
				else if (!strncmp(debut, "err", 3) && (debut[3] == ' ' || !debut[3]))
					code = 1;
			}
			debut = fin + 1;
		}
		fflush(stdout);
		len = strlen(debut);
		memmove(recu, debut, len + 1);
		if (len == sizeof(recu) - 1)
			len = 0;
		if (code != 2 && !veille)
			break;
	}
	close(fd);
	return code;
}
