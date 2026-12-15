// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages : ce que zmodemd dépose quand un SMS n'est pas du
 * texte qu'on peut montrer, reconnu pour l'afficher proprement (jamais un fil
 * cassé, jamais une phrase française dans une autre langue).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Ce que zmodemd (kernel/beyond1lte/modem/zmodemd, shell 15) écrit aujourd'hui
 * dans le texte d'une ligne « in » :
 *  - un SMS en 8 bits (données, notification de MMS par WAP push, port 2948) :
 *    « (message de N octets, pas du texte) » (zmodem_sms.py, decode_deliver),
 *    une fois par partie quand il en a plusieurs (zmodemd.py, garde_partie) ;
 *  - un PDU illisible : « (SMS illisible, garde pour l examen) », expéditeur
 *    « ? » (zmodemd.py, illisible) ;
 *  - un SMS en plusieurs parties resté incomplet un jour : « […] » à la place
 *    de chaque partie manquante (zmodemd.py, vieilles_parties).
 * Une marque à lire par un programme est demandée au shell 15 ; d'ici là, ces
 * phrases exactes sont reconnues ici, et rien d'autre : le texte d'une
 * personne qui leur ressemble sans être exactement elles reste son texte.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "messages.h"

#define DONNEES_DEBUT "(message de "
#define DONNEES_FIN " octets, pas du texte)"
#define ILLISIBLE "(SMS illisible, garde pour l examen)"
#define MANQUE "[\xe2\x80\xa6]"	/* « […] » */

enum msg_special msg_special(const char *texte, long *octets) {
	if (octets) *octets = 0;
	if (!texte) return MSG_TEXTE;
	if (!strcmp(texte, ILLISIBLE)) return MSG_ILLISIBLE;
	/* une suite de « (message de N octets, pas du texte) », rien d'autre */
	const char *p = texte;
	long total = 0;
	int n = 0;
	while (!strncmp(p, DONNEES_DEBUT, strlen(DONNEES_DEBUT))) {
		char *fin;
		p += strlen(DONNEES_DEBUT);
		long v = strtol(p, &fin, 10);
		if (fin == p || v < 0 || strncmp(fin, DONNEES_FIN, strlen(DONNEES_FIN))) return MSG_TEXTE;
		total += v;
		n++;
		p = fin + strlen(DONNEES_FIN);
	}
	if (n > 0 && !*p) {
		if (octets) *octets = total;
		return MSG_DONNEES;
	}
	if (n == 0 && strstr(texte, MANQUE)) return MSG_INCOMPLET;
	return MSG_TEXTE;
}

/* La phrase à montrer à la place du texte (dans la langue de l'écran), ou
 * NULL : le texte est à montrer tel quel. */
const char *msg_special_phrase(enum msg_special s, long octets, char *out, size_t n) {
	switch (s) {
	case MSG_DONNEES:
		snprintf(out, n, ZT_("A data message of %ld bytes that ztOS cannot show yet (a picture message, MMS, or a service message)."), octets);
		return out;
	case MSG_ILLISIBLE:
		snprintf(out, n, "%s", ZT_("A text message arrived that could not be read. It is kept on the phone for examination."));
		return out;
	default:
		return NULL;
	}
}
