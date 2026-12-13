/*
 * test-desinstaller-lecture-seule : « désinstaller » de l'appui long du shell
 * sur un système en lecture seule (correctif 0091 de ztMETRO, ztOS 0.5.2).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 * Licence : GPL-2.0-or-later, comme ztmetro.c qu'il inclut.
 *
 * Compilé par scripts/test-ztstore-lecture-seule.sh dans la racine arm64, à la
 * place de ztmetro.c (qu'il inclut, son main renommé), comme le Makefile
 * compile ztmetro. Lancé dans le même espace de noms que l'essai du Store :
 * la racine arm64 est remontée en lecture seule (comme l'EROFS du système),
 * /tmp/zt est inscriptible, /tmp/zt/ro-db en lecture seule ; un faux pacman en
 * tête du PATH répond « foot » à -Qoq (le paquet de tout fichier).
 *   - .desktop d'un paquet dans la racine (/usr/share/applications/foot.desktop,
 *     lecture seule) : pas de « désinstaller » ;
 *   - .desktop dans /tmp/zt/ro-db (lecture seule) : non plus ;
 *   - .desktop sur /tmp/zt (inscriptible) : « désinstaller » (paquet), comme avant ;
 *   - appli de la SDK (~/.local/share/ztos/apps/ID) : « désinstaller » (SDK),
 *     même avec son .desktop en lecture seule ;
 *   - sans .desktop : rien.
 * Sortie : « OK … » ou « KO … », code 0 seulement si tout est OK.
 */
#define main ztmetro_main
#include "../ztmetro.c"
#undef main

static int ok, ko;
static void verdict(bool good, const char *what) {
	printf("%s  %s\n", good ? "OK" : "KO", what);
	if (good) {
		ok++;
	} else {
		ko++;
	}
}

static enum app_uninstall_kind essai(const char *command, const char *desktop, char target[160]) {
	struct app_item it;
	memset(&it, 0, sizeof(it));
	snprintf(it.name, sizeof(it.name), "essai");
	snprintf(it.command, sizeof(it.command), "%s", command);
	snprintf(it.desktop_path, sizeof(it.desktop_path), "%s", desktop);
	target[0] = 0;
	return item_uninstall_target(&it, target);
}

int main(int argc, char **argv) {
	char target[160];
	const char *rw = argc > 1 ? argv[1] : "/tmp/zt/rw.desktop";
	const char *ro = argc > 2 ? argv[2] : "/tmp/zt/ro-db/ro.desktop";
	verdict(access("/usr/share/applications/foot.desktop", R_OK) == 0, "la racine a foot.desktop (lecture seule)");
	verdict(essai("foot", "/usr/share/applications/foot.desktop", target) == APP_REMOVE_NONE,
		"paquet du système (racine en lecture seule) : pas de « désinstaller »");
	verdict(essai("foot", ro, target) == APP_REMOVE_NONE, ".desktop en lecture seule : pas de « désinstaller »");
	verdict(essai("foot", rw, target) == APP_REMOVE_PACKAGE && !strcmp(target, "foot"),
		".desktop inscriptible, paquet foot : « désinstaller » (paquet), comme avant");
	verdict(essai("/home/metro/.local/share/ztos/apps/abc.def", ro, target) == APP_REMOVE_SDK && !strcmp(target, "abc.def"),
		"appli de la SDK (dans les données) : « désinstaller » (SDK) gardé");
	verdict(essai("foot", "", target) == APP_REMOVE_NONE, "sans .desktop : rien");
	printf("== %d OK, %d KO\n", ok, ko);
	return ko ? 1 : 0;
}
