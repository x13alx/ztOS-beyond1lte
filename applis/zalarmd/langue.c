// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, les mots montrés à l'utilisateur (tuile, notifications), dans la
 * langue du système : français, anglais (États-Unis ou Royaume-Uni),
 * allemand. Même règle que ztlang de ztMETRO (core/ztlang.h) : la ligne
 * « language = en | en-GB | fr | de » de ~/.config/ztmetro/config, sinon
 * LANG, sinon l'anglais des États-Unis. Et le format de l'heure : « clock
 * = 24 | 12 » (l'anglais des États-Unis est en 12 h si rien n'est dit),
 * « clock_ampm = yes | no ».
 * Relu à chaque usage : c'est rare (une tuile réécrite, une notification),
 * et un changement dans Paramètres se voit sans relancer le service.
 * zalarmd n'est pas lié au cœur de ztMETRO : il ne peut pas prendre ztlang.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "langue.h"

static const char *const mots[ZL_LANGUES][ZM_NOMBRE] = {
	[ZL_EN] = {
		[ZM_APPLI] = "Clock",
		[ZM_PROCHAINE] = "next alarm",
		[ZM_MINUTEUR] = "timer",
		[ZM_MINUTEUR_FIN] = "timer: ends at %s",
		[ZM_LUNDI] = "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
		[ZM_MANQUEE] = "Missed alarm",
		[ZM_MANQUEE_T] = "The %s alarm did not ring.",
		[ZM_FINI] = "Timer done",
		[ZM_FINI_T] = "The timer ended while the phone was off.",
		[ZM_SANS_SON] = "Alarm without sound",
		[ZM_SANS_SON_T] = "The sound could not be played.",
		[ZM_BASE] = "Alarms reset",
		[ZM_BASE_T] = "The alarm list was damaged. It is kept aside in %s; set your alarms again.",
		[ZM_BASE_KO] = "The alarm list cannot be opened: no alarm will ring.",
	},
	[ZL_FR] = {
		[ZM_APPLI] = "Horloge",
		[ZM_PROCHAINE] = "prochaine alarme",
		[ZM_MINUTEUR] = "minuteur",
		[ZM_MINUTEUR_FIN] = "minuteur : fin à %s",
		[ZM_LUNDI] = "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche",
		[ZM_MANQUEE] = "Alarme manquée",
		[ZM_MANQUEE_T] = "L'alarme de %s n'a pas sonné.",
		[ZM_FINI] = "Minuteur terminé",
		[ZM_FINI_T] = "Le minuteur s'est terminé pendant l'arrêt.",
		[ZM_SANS_SON] = "Alarme sans son",
		[ZM_SANS_SON_T] = "Le son n'a pas pu être joué.",
		[ZM_BASE] = "Alarmes à régler de nouveau",
		[ZM_BASE_T] = "La liste des alarmes était abîmée. Elle est gardée de côté dans %s ; réglez vos alarmes de nouveau.",
		[ZM_BASE_KO] = "La liste des alarmes ne s'ouvre pas : aucune alarme ne sonnera.",
	},
	[ZL_DE] = {
		[ZM_APPLI] = "Uhr",
		[ZM_PROCHAINE] = "nächster Wecker",
		[ZM_MINUTEUR] = "Timer",
		[ZM_MINUTEUR_FIN] = "Timer: Ende um %s",
		[ZM_LUNDI] = "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag",
		[ZM_MANQUEE] = "Verpasster Wecker",
		[ZM_MANQUEE_T] = "Der Wecker um %s hat nicht geklingelt.",
		[ZM_FINI] = "Timer abgelaufen",
		[ZM_FINI_T] = "Der Timer ist abgelaufen, während das Telefon aus war.",
		[ZM_SANS_SON] = "Wecker ohne Ton",
		[ZM_SANS_SON_T] = "Der Ton konnte nicht abgespielt werden.",
		[ZM_BASE] = "Wecker neu stellen",
		[ZM_BASE_T] = "Die Weckerliste war beschädigt. Sie bleibt in %s erhalten; bitte die Wecker neu stellen.",
		[ZM_BASE_KO] = "Die Weckerliste lässt sich nicht öffnen: kein Wecker wird klingeln.",
	},
};

struct reglages {
	enum za_langue langue;
	bool gb;		/* en-GB : 24 h par défaut */
	int horloge;		/* 12, 24, ou 0 si la configuration ne dit rien */
	bool ampm;
};

static void lit(struct reglages *r)
{
	char chemin[512], ligne[160], v[32];
	const char *maison = getenv("HOME"), *lang = getenv("LANG");
	bool dit = false;
	FILE *f;

	memset(r, 0, sizeof(*r));
	r->langue = ZL_EN;
	r->ampm = true;
	snprintf(chemin, sizeof(chemin), "%s/.config/ztmetro/config", maison ? maison : "");
	f = fopen(chemin, "r");
	while (f && fgets(ligne, sizeof(ligne), f)) {
		if (sscanf(ligne, " language = %31s", v) == 1) {
			dit = true;
			r->langue = !strcmp(v, "fr") ? ZL_FR : !strcmp(v, "de") ? ZL_DE : ZL_EN;
			r->gb = !strcmp(v, "en-GB");
		} else if (sscanf(ligne, " clock = %31s", v) == 1) {
			r->horloge = !strcmp(v, "12") ? 12 : !strcmp(v, "24") ? 24 : 0;
		} else if (sscanf(ligne, " clock_ampm = %31s", v) == 1) {
			r->ampm = strcmp(v, "no") != 0;
		}
	}
	if (f)
		fclose(f);
	if (!dit && lang) {
		if (!strncmp(lang, "fr", 2))
			r->langue = ZL_FR;
		else if (!strncmp(lang, "de", 2))
			r->langue = ZL_DE;
		else if (!strncmp(lang, "en_GB", 5))
			r->gb = true;
	}
}

enum za_langue za_langue(void)
{
	struct reglages r;

	lit(&r);
	return r.langue;
}

const char *za_mot(enum za_mot m)
{
	enum za_langue l = za_langue();

	if (m < 0 || m >= ZM_NOMBRE || !mots[l][m])
		return mots[ZL_EN][m >= 0 && m < ZM_NOMBRE ? m : ZM_APPLI];
	return mots[l][m];
}

const char *za_jour(int lundi0)
{
	return za_mot((enum za_mot)(ZM_LUNDI + ((lundi0 % 7) + 7) % 7));
}

/* le modèle avec son « %s » remplacé par la valeur (pas de printf sur un texte variable) */
void za_remplit(char *out, size_t n, const char *modele, const char *valeur)
{
	const char *p = strstr(modele, "%s");

	if (!p)
		snprintf(out, n, "%s", modele);
	else
		snprintf(out, n, "%.*s%s%s", (int)(p - modele), modele, valeur, p + 2);
}

void za_heure(char *out, size_t n, int h, int m)
{
	struct reglages r;
	bool douze;

	lit(&r);
	douze = r.horloge ? r.horloge == 12 : (r.langue == ZL_EN && !r.gb);
	if (!douze)
		snprintf(out, n, "%02d:%02d", h, m);
	else if (r.ampm)
		snprintf(out, n, "%d:%02d %s", h % 12 ? h % 12 : 12, m, h < 12 ? "AM" : "PM");
	else
		snprintf(out, n, "%d:%02d", h % 12 ? h % 12 : 12, m);
}
