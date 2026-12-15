// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages : la tuile vivante de Messages, par le contrat des
 * « signaux de tuile » de ztMETRO (TILE-SIGNALS.md de beyondx b05e159) : un
 * fichier $XDG_RUNTIME_DIR/ztos-live/ztmessages, des lignes champ=valeur,
 * remplacé d'un coup (fichier voisin, rename) ; le shell le surveille par
 * inotify, rien n'interroge.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Ce qui est écrit, et seulement quand il y a des messages non lus :
 *	count=N		le nombre de messages reçus non lus (coin de la tuile)
 *	title=Messages	(ou sa traduction)
 *	line=NOM	le dernier expéditeur non lu (nom de la fiche, sinon le numéro)
 *	line=TEXTE	le début de son dernier message
 * Plus rien de non lu : le fichier est retiré (la tuile redevient simple). Il
 * n'est réécrit que si son contenu change. Le texte des gens n'est jamais
 * traduit ; un « | » ou une fin de ligne dans un nom ou un texte devient une
 * espace (le contrat les interdit).
 *
 * Le compteur de l'écran de verrouillage lit le même fichier (count= seul :
 * ni nom ni texte sous le verrou) : c'est au shell 4 de le poser (fichier
 * « prêt » du shell 2).
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "messages.h"

#define CLE_TUILE "ztmessages"

static void propre(char *out, size_t n, const char *s, size_t max_octets) {
	size_t o = 0;
	for (const char *c = s ? s : ""; *c && o + 1 < n && o < max_octets; c++) {
		out[o++] = (*c == '\n' || *c == '\r' || *c == '\t' || *c == '|') ? ' ' : *c;
	}
	/* pas de caractère coupé en deux à la fin */
	while (o && ((unsigned char)out[o - 1] & 0xc0) == 0x80) o--;
	if (o && (unsigned char)out[o - 1] >= 0xc0) o--;
	out[o] = 0;
}

bool msg_tuile_chemin(char *out, size_t n) {
	const char *run = getenv("XDG_RUNTIME_DIR");
	if (!run || !run[0]) return false;
	return (size_t)snprintf(out, n, "%s/ztos-live/" CLE_TUILE, run) < n;
}

/* Le contenu du signal, "" s'il n'y a rien de non lu. */
void msg_tuile_contenu(char *out, size_t n) {
	if (n) out[0] = 0;
	if (!msg.t) return;
	int non_lus = zct_message_non_lus(msg.t);
	if (non_lus <= 0) return;
	const struct msg_fil *f = NULL;
	for (int i = 0; i < msg.n_fils && !f; i++) {
		if (msg.fils[i].non_lus > 0) f = &msg.fils[i];
	}
	char nom[120] = "", texte[120] = "";
	if (f) {
		propre(nom, sizeof(nom), f->nom, 80);
		/* l'aperçu montre le brouillon quand il y en a un : jamais sur la tuile */
		if (!f->brouillon) propre(texte, sizeof(texte), f->apercu, 90);
	}
	size_t o = (size_t)snprintf(out, n, "count=%d\ntitle=%s\n", non_lus, ZT_("Messages"));
	if (o < n && nom[0]) o += (size_t)snprintf(out + o, n - o, "line=%s\n", nom);
	if (o < n && texte[0]) snprintf(out + o, n - o, "line=%s\n", texte);
}

int msg_tuile_ecrire(void) {
	char chemin[600], dossier[600], contenu[600];
	if (!msg_tuile_chemin(chemin, sizeof(chemin))) return -1;
	msg_tuile_contenu(contenu, sizeof(contenu));
	if (!contenu[0]) {
		if (unlink(chemin) == 0) return 1;
		return errno == ENOENT ? 0 : -1;
	}
	size_t taille = 0;
	char *avant = zc_lire_fichier(chemin, 4096, &taille);
	bool pareil = avant && !strcmp(avant, contenu);
	free(avant);
	if (pareil) return 0;
	snprintf(dossier, sizeof(dossier), "%s", chemin);
	*strrchr(dossier, '/') = 0;
	if (!zc_creer_dossier(dossier)) return -1;
	/* zc_ecrire_atomique : fichier voisin, fsync, rename (le contrat demande KEY.new puis rename) */
	return zc_ecrire_atomique(chemin, contenu, strlen(contenu), 0600) ? 1 : -1;
}
