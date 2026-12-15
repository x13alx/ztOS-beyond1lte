// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : le socle lui-même. zc_init, les tables de
 * langue ajoutées (correctif 0300 du cœur), le dossier personnel d'essai.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "zc.h"

static int ko;

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

int main(void) {
	const char *maison = getenv("HOME");
	verifie(maison && strstr(maison, "/maison/"), "le test tourne dans un dossier personnel d'essai");
	verifie(!zc_init(NULL) && !zc_init("") && !zc_init("a/b"), "zc_init refuse un nom vide ou avec « / »");
	verifie(!strcmp(zc_appli(), ""), "zc_appli vide avant zc_init");
	verifie(zt_lang() == ZT_FR, "la langue du banc est le français");
	verifie(!strcmp(ZT_("ztOS common pieces"), "ztOS common pieces"),
		"avant zc_init, la clé de commun/ n'est pas traduite");
	verifie(zc_init("essai"), "zc_init(\"essai\")");
	verifie(!strcmp(zc_appli(), "essai"), "zc_appli rend le nom");
	verifie(!strcmp(ZT_("ztOS common pieces"), "pièces communes de ztOS"),
		"après zc_init, la table de commun/ répond (zt_lang_add)");
	verifie(!strcmp(ZT_("settings"), "paramètres"), "la table du cœur répond toujours");
	verifie(!strcmp(ZT_("yesterday"), "hier") && !strcmp(ZT_("%d min ago"), "il y a %d min"),
		"les clés de zc_date_relative sont traduites");
	verifie(!strcmp(ZT_("no such key anywhere"), "no such key anywhere"), "une clé absente sort telle quelle");
	verifie((umask(077) & 077) == 077, "umask 077 posé");
	verifie(zc_init("essai"), "un second zc_init ne casse rien");
	static const struct zt_pair plus[] = { { "b key", "clé b" }, { "a key", "clé a" } };
	verifie(zt_lang_add(ZT_FR, plus, 2), "une table d'appli s'ajoute");
	verifie(!strcmp(ZT_("a key"), "clé a") && !strcmp(ZT_("b key"), "clé b"), "table non triée : les deux clés répondent");
	verifie(!zt_lang_add(ZT_FR, plus, 0) && !zt_lang_add(ZT_FR, NULL, 2), "table vide refusée");
	int n = 0;
	while (zt_lang_add(ZT_DE, plus, 2)) {
		n++;
	}
	verifie(n == ZT_EXTRA_TABLES - 3, "seize tables au plus, puis refus");
	printf("%s test-socle (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
