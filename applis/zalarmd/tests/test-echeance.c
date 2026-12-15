// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, essai unitaire du calcul des échéances et des champs du
 * protocole. Natif, sans service, sans horloge : les instants sont donnés.
 * Fuseau : Europe/Paris (heure d'été 2027 : 28 mars et 31 octobre), puis
 * Australia/Lord_Howe (saut d'une demi-heure) et UTC.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>

#include "zalarmd.h"

static int fautes, essais;

#define VRAI(cond, ...) \
	do { \
		essais++; \
		if (!(cond)) { \
			fautes++; \
			printf("FAUTE l.%d : ", __LINE__); \
			printf(__VA_ARGS__); \
			printf("\n"); \
		} \
	} while (0)

static void fuseau(const char *nom)
{
	setenv("TZ", nom, 1);
	tzset();
}

/* l'instant UTC d'une date donnée en UTC */
static long long utc(int an, int mois, int jour, int h, int m, int s)
{
	struct tm tm = { .tm_year = an - 1900, .tm_mon = mois - 1, .tm_mday = jour,
		.tm_hour = h, .tm_min = m, .tm_sec = s };

	return (long long)timegm(&tm);
}

static void egal(long long vu, long long voulu, int ligne, const char *quoi)
{
	essais++;
	if (vu != voulu) {
		fautes++;
		printf("FAUTE l.%d : %s : %lld au lieu de %lld (écart %lld s)\n", ligne, quoi, vu, voulu,
		       vu - voulu);
	}
}
#define EGAL(vu, voulu, quoi) egal(vu, voulu, __LINE__, quoi)

static void essai_instant(void)
{
	fuseau("Europe/Paris");
	/* hiver : UTC+1 ; été : UTC+2 */
	EGAL(za_instant_local(2027, 1, 4, 7, 0), utc(2027, 1, 4, 6, 0, 0), "7:00 en hiver");
	EGAL(za_instant_local(2027, 7, 5, 7, 0), utc(2027, 7, 5, 5, 0, 0), "7:00 en été");
	/* 28 mars 2027, 02:00 -> 03:00 : 02:30 n'existe pas, devient 03:30 (01:30 UTC) */
	EGAL(za_instant_local(2027, 3, 28, 2, 30), utc(2027, 3, 28, 1, 30, 0), "heure qui n'existe pas");
	EGAL(za_instant_local(2027, 3, 28, 1, 59), utc(2027, 3, 28, 0, 59, 0), "juste avant le saut");
	EGAL(za_instant_local(2027, 3, 28, 3, 0), utc(2027, 3, 28, 1, 0, 0), "juste après le saut");
	/* 31 octobre 2027, 03:00 -> 02:00 : 02:30 arrive deux fois, la première (00:30 UTC) */
	EGAL(za_instant_local(2027, 10, 31, 2, 30), utc(2027, 10, 31, 0, 30, 0), "heure doublée");
	EGAL(za_instant_local(2027, 10, 31, 1, 30), utc(2027, 10, 30, 23, 30, 0), "avant l'heure doublée");
	EGAL(za_instant_local(2027, 10, 31, 3, 30), utc(2027, 10, 31, 2, 30, 0), "après l'heure doublée");

	/* Lord Howe : +10:30 en hiver, +11 en été ; le 3 octobre 2027, 02:00 -> 02:30 */
	fuseau("Australia/Lord_Howe");
	EGAL(za_instant_local(2027, 10, 3, 2, 15), utc(2027, 10, 2, 15, 45, 0), "saut d'une demi-heure");
	/* le 4 avril 2027, 02:00 -> 01:30 : 01:45 arrive deux fois */
	EGAL(za_instant_local(2027, 4, 4, 1, 45), utc(2027, 4, 3, 14, 45, 0), "demi-heure doublée");
}

static void essai_occurrence(void)
{
	long long lundi_6h = utc(2027, 1, 4, 5, 0, 0);	/* lundi 4 janvier 2027, 06:00 à Paris */

	fuseau("Europe/Paris");
	/* tous les jours */
	EGAL(za_occurrence_apres(7, 0, 0, 0, lundi_6h), utc(2027, 1, 4, 6, 0, 0), "le jour même");
	EGAL(za_occurrence_apres(5, 0, 0, 0, lundi_6h), utc(2027, 1, 5, 4, 0, 0), "le lendemain");
	/* strictement après la base */
	EGAL(za_occurrence_apres(6, 0, 0, 0, lundi_6h), utc(2027, 1, 5, 5, 0, 0), "base égale : la suivante");
	EGAL(za_occurrence_apres(6, 0, 0, 0, lundi_6h - 1), lundi_6h, "base une seconde avant");
	/* masque : bit 0 = lundi ... bit 6 = dimanche */
	EGAL(za_occurrence_apres(7, 0, 1, 0, lundi_6h), utc(2027, 1, 4, 6, 0, 0), "lundi, un lundi");
	EGAL(za_occurrence_apres(5, 0, 1, 0, lundi_6h), utc(2027, 1, 11, 4, 0, 0), "lundi suivant");
	EGAL(za_occurrence_apres(7, 0, 2, 0, lundi_6h), utc(2027, 1, 5, 6, 0, 0), "mardi");
	EGAL(za_occurrence_apres(7, 0, 64, 0, lundi_6h), utc(2027, 1, 10, 6, 0, 0), "dimanche");
	EGAL(za_occurrence_apres(7, 0, 96, 0, lundi_6h), utc(2027, 1, 9, 6, 0, 0), "samedi et dimanche");
	EGAL(za_occurrence_apres(7, 0, 31, 0, utc(2027, 1, 8, 6, 0, 0)), utc(2027, 1, 11, 6, 0, 0),
	     "jours ouvrés, du vendredi au lundi");
	/* date fixée */
	EGAL(za_occurrence_apres(7, 0, 0, 20270214, lundi_6h), utc(2027, 2, 14, 6, 0, 0), "date à venir");
	EGAL(za_occurrence_apres(7, 0, 0, 20270101, lundi_6h), 0, "date passée");
	/* la veille du passage à l'heure d'été, alarme de 02:30 tous les jours */
	EGAL(za_occurrence_apres(2, 30, 0, 0, utc(2027, 3, 27, 12, 0, 0)), utc(2027, 3, 28, 1, 30, 0),
	     "02:30 le jour du saut");
	EGAL(za_occurrence_apres(2, 30, 0, 0, utc(2027, 3, 28, 1, 30, 0)), utc(2027, 3, 29, 0, 30, 0),
	     "02:30 le lendemain du saut");
	/* heure doublée : une seule sonnerie */
	EGAL(za_occurrence_apres(2, 30, 0, 0, utc(2027, 10, 31, 0, 30, 0)), utc(2027, 11, 1, 1, 30, 0),
	     "02:30 doublée : pas de seconde sonnerie");
	/* passage d'année, d'un mois de 31 jours */
	EGAL(za_occurrence_apres(0, 5, 0, 0, utc(2026, 12, 31, 22, 0, 0)), utc(2026, 12, 31, 23, 5, 0),
	     "00:05 le 1er janvier");

	VRAI(za_date_valide(20270228), "28 février 2027");
	VRAI(!za_date_valide(20270229), "29 février 2027");
	VRAI(za_date_valide(20280229), "29 février 2028");
	VRAI(!za_date_valide(20271301), "mois 13");
	VRAI(!za_date_valide(0), "date nulle");
}

static void essai_alarme(void)
{
	long long lundi_6h = utc(2027, 1, 4, 5, 0, 0);
	long long lundi_7h = utc(2027, 1, 4, 6, 0, 0);
	struct za_alarme a = { .heure = 7, .minute = 0, .active = 1, .arme_le = lundi_6h };

	fuseau("Europe/Paris");
	/* une fois : la première occurrence après l'armement, puis plus rien */
	EGAL(za_prochaine(&a), lundi_7h, "une fois, armée à 6 h");
	a.traite_le = lundi_7h;
	EGAL(za_prochaine(&a), 0, "une fois, traitée");
	/* avec un report en cours */
	a.report_le = lundi_7h + 600;
	EGAL(za_prochaine(&a), lundi_7h + 600, "report");
	a.active = 0;
	EGAL(za_prochaine(&a), 0, "désactivée");

	/* répétée : après la dernière traitée, et le report ne fait pas sauter le lendemain */
	a = (struct za_alarme){ .heure = 7, .minute = 0, .jours = 127, .active = 1, .arme_le = lundi_6h };
	EGAL(za_prochaine(&a), lundi_7h, "répétée");
	a.traite_le = lundi_7h;
	EGAL(za_prochaine(&a), lundi_7h + 86400, "répétée, le lendemain");
	a.report_le = lundi_7h + 600;
	EGAL(za_prochaine(&a), lundi_7h + 600, "répétée, report d'abord");
	EGAL(za_occurrence_reguliere(&a), lundi_7h + 86400, "répétée, le lendemain gardé");
	/* l'heure a reculé d'un jour : l'occurrence redevenue future n'est pas sautée */
	a.report_le = 0;
	a.traite_le = lundi_7h + 86400;
	VRAI(za_recale(&a, lundi_6h + 1800), "recul d'un jour : recalée");
	EGAL(za_prochaine(&a), lundi_7h, "heure reculée d'un jour");
	/* recul de quelques secondes juste après la sonnerie : elle ne resonne pas */
	a.traite_le = lundi_7h;
	VRAI(!za_recale(&a, lundi_7h - 5), "recul de 5 s : rien à recaler");
	EGAL(za_prochaine(&a), lundi_7h + 86400, "recul de 5 s : pas de seconde sonnerie");
	/* alarme d'une fois armée dans un futur qui n'a pas eu lieu */
	a = (struct za_alarme){ .heure = 7, .minute = 0, .active = 1, .arme_le = lundi_6h + 86400 };
	VRAI(za_recale(&a, lundi_6h), "armement ramené");
	EGAL(za_prochaine(&a), lundi_7h, "une fois, après un recul");
}

static void essai_champs(void)
{
	char texte[128] = "h=7|m=0|libelle=R%C3%A9veil %7C du matin%25|son=";
	char sortie[64], faux1[] = "h", faux2[] = "h=1|h=2", faux3[] = "x=%zz", faux4[] = "=3";
	char faux5[] = "x=%00";
	struct za_champs c;
	long long v = -1;

	VRAI(za_champs_lit(texte, &c) == 0 && c.n == 4, "quatre champs");
	VRAI(!strcmp(za_champ(&c, "libelle"), "Réveil | du matin%"), "valeur déséchappée");
	VRAI(za_champ(&c, "son") && !za_champ(&c, "son")[0], "valeur vide");
	VRAI(!za_champ(&c, "absent"), "champ absent");
	VRAI(za_champ_entier(&c, "h", 0, 23, &v) == 1 && v == 7, "entier");
	VRAI(za_champ_entier(&c, "h", 8, 23, &v) == -1, "entier hors bornes");
	VRAI(za_champ_entier(&c, "absent", 0, 1, &v) == 0, "entier absent");
	VRAI(za_champ_entier(&c, "libelle", 0, 1, &v) == -1, "pas un entier");
	VRAI(za_champs_lit(faux1, &c) == -1, "champ sans =");
	VRAI(za_champs_lit(faux2, &c) == -1, "clé répétée");
	VRAI(za_champs_lit(faux3, &c) == -1, "pourcent faux");
	VRAI(za_champs_lit(faux4, &c) == -1, "clé vide");
	VRAI(za_champs_lit(faux5, &c) == -1, "octet nul refusé");
	za_echappe("a|b%c\nd", sortie, sizeof(sortie));
	VRAI(!strcmp(sortie, "a%7Cb%25c%0Ad"), "échappement : %s", sortie);
	VRAI(za_echappe("||||", sortie, 8) == 6 && !strcmp(sortie, "%7C%7C"), "échappement tronqué : %s", sortie);
	VRAI(za_texte_propre("Réveil") && !za_texte_propre("a\tb"), "texte propre");
}

/* l'état du réveil : de faux dossiers de RTC (rien n'est lu de la vraie) */
static void essai_reveil(void)
{
	char d[] = "/tmp/za-rtc-XXXXXX", f[128];
	FILE *x;

	if (!mkdtemp(d)) {
		VRAI(0, "dossier temporaire");
		return;
	}
	VRAI(!strcmp(za_reveil_etat_dans(d, false), "sans-droit"), "sans CAP_WAKE_ALARM");
	VRAI(!strcmp(za_reveil_etat_dans(d, true), "sans-rtc"), "rtc sans wakealarm");
	snprintf(f, sizeof(f), "%s/wakealarm", d);
	x = fopen(f, "w");
	if (x)
		fclose(x);
	VRAI(!strcmp(za_reveil_etat_dans(d, true), "rtc-sans-reveil"), "wakealarm, pas de power/wakeup");
	snprintf(f, sizeof(f), "%s/device", d);
	mkdir(f, 0700);
	snprintf(f, sizeof(f), "%s/device/power", d);
	mkdir(f, 0700);
	snprintf(f, sizeof(f), "%s/device/power/wakeup", d);
	x = fopen(f, "w");
	if (x) {
		fputs("disabled\n", x);
		fclose(x);
	}
	VRAI(!strcmp(za_reveil_etat_dans(d, true), "rtc-sans-reveil"), "réveil désactivé");
	x = fopen(f, "w");
	if (x) {
		fputs("enabled\n", x);
		fclose(x);
	}
	VRAI(!strcmp(za_reveil_etat_dans(d, true), "alarm"), "réveil prêt");
	VRAI(strstr(za_reveil_phrase("sans-rtc"), "IMPOSSIBLE") != NULL, "phrase d'un refus");
}

int main(void)
{
	essai_instant();
	essai_occurrence();
	essai_alarme();
	essai_champs();
	essai_reveil();
	printf("test-echeance : %d essais, %d faute(s)\n", essais, fautes);
	return fautes ? 1 : 0;
}
