/*
 * test-etat-charge-zbatt : l'état de charge quand la jauge du noyau dit
 * « Unknown » (correctif 0113 de ztMETRO, écart E17 de
 * docs/versions/052-max77705.md), ztOS 0.5.2.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12
 * (branche integration-052).
 * Licence : GPL-2.0-or-later, comme core/ztos-hw.h qu'il inclut.
 *
 * Compilé par scripts/test-etat-charge-zbatt.sh avec le core/ztos-hw.h de
 * ztMETRO une fois tous nos correctifs appliqués, ZT_HW_ROOT posé sur un
 * dossier d'essai : le vrai hw_status_or_zbatt y lit <dossier>/run/zbatt/status.
 * Chaque cas : ce qu'a dit la jauge, ce que zbatt-pub publie (absent, vide ou
 * un état), ce qui doit en sortir.
 * Sortie : « OK … » ou « KO … », code 0 seulement si tout est OK.
 */
#include <errno.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>
#include "ztos-hw.h"

static int ok, ko;

/* /run/zbatt/status : NULL l'enlève, sinon son contenu tel quel */
static void zbatt(const char *texte) {
	unlink(HW_ZBATT_STATUS);
	if (!texte) return;
	FILE *f = fopen(HW_ZBATT_STATUS, "w");
	if (!f) {
		printf("KO  écriture de %s : %s\n", HW_ZBATT_STATUS, strerror(errno));
		exit(1);
	}
	fputs(texte, f);
	fclose(f);
}

static void cas(const char *quoi, const char *jauge, const char *publie, size_t taille, const char *attendu) {
	char out[64];
	snprintf(out, sizeof(out), "%s", jauge);
	zbatt(publie);
	hw_status_or_zbatt(out, taille);
	bool bon = strcmp(out, attendu) == 0;
	printf("%s  %s : « %s » (attendu « %s »)\n", bon ? "OK" : "KO", quoi, out, attendu);
	if (bon) ok++;
	else ko++;
}

int main(void) {
	if (!ZT_HW_ROOT[0] || strncmp(HW_ZBATT_STATUS, ZT_HW_ROOT, strlen(ZT_HW_ROOT)) != 0) {
		printf("KO  ZT_HW_ROOT non posé : l'essai lirait le vrai /run/zbatt\n");
		return 1;
	}
	/* E17 : la jauge du noyau sans pilote du chargeur */
	cas("« Unknown », zbatt en charge", "Unknown", "Charging\n", 64, "Charging");
	cas("« Unknown », zbatt pleine", "Unknown", "Full\n", 64, "Full");
	cas("« Unknown », zbatt « Not charging »", "Unknown", "Not charging\n", 64, "Not charging");
	cas("« Unknown », zbatt sur batterie", "Unknown", "Discharging\n", 64, "Discharging");
	cas("« Unknown », fin de ligne \\r\\n", "Unknown", "Charging\r\n", 64, "Charging");
	/* comme avant 0113 : pas de jauge (MAX77705=0, le défaut) */
	cas("pas de jauge, zbatt en charge", "", "Charging\n", 64, "Charging");
	cas("pas de jauge, rien de zbatt", "", NULL, 64, "");
	/* la jauge connaît l'état : il est gardé */
	cas("jauge « Charging », zbatt autre", "Charging", "Discharging\n", 64, "Charging");
	cas("jauge « Full », zbatt autre", "Full", "Charging\n", 64, "Full");
	cas("jauge « Not charging », zbatt autre", "Not charging", "Charging\n", 64, "Not charging");
	cas("jauge « Discharging », zbatt absent", "Discharging", NULL, 64, "Discharging");
	/* zbatt ne sait pas : ce qu'a dit la jauge reste */
	cas("« Unknown », zbatt absent", "Unknown", NULL, 64, "Unknown");
	cas("« Unknown », zbatt vide", "Unknown", "", 64, "Unknown");
	cas("« Unknown », zbatt une ligne vide", "Unknown", "\n", 64, "Unknown");
	/* tailles : celle de ztmetro.c (status[24]), et une trop courte */
	cas("tampon de 24 (ztmetro.c)", "Unknown", "Not charging\n", 24, "Not charging");
	cas("tampon de 8 : coupé, jamais débordé", "Unknown", "Not charging\n", 8, "Not cha");
	zbatt(NULL);
	printf("== %d OK, %d KO\n", ok, ko);
	return ko ? 1 : 0;
}
