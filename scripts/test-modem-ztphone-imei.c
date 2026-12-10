/*
 * test-modem-ztphone-imei : la lecture de l'IMEI par ztphone (correctif
 * ztMETRO 0026) essayée sur le PC, sans cairo ni écran
 * (scripts/test-modem-b1lte.sh, marche M8). Écrit pour ztOS beyond1lte,
 * 2026-12-04.
 *
 * Les fonctions de ztphone.c (de « #define IMEI_WAIT_MS » à imei_code,
 * exclue) sont extraites par test-modem-b1lte.sh dans ztphone-imei.inc ;
 * ici, seulement ce qu'elles demandent au reste de ztMETRO (want_redraw,
 * zt_tr, zmc_now_ms, keypad_note…).
 *
 *   test-modem-ztphone-imei take MS     une attente commencée à 1 ms, lue à MS
 *
 * Sortie : « shown=[…] note=[…] asked=N redraws=N left=0|1 » (left : le
 * fichier, ou un lien à sa place, est encore là), puis, après la touche
 * suivante (note_clear), « after shown=[…] line=[…] note=[…] asked=N ».
 * Le fichier est $XDG_RUNTIME_DIR/ztphone-imei, comme sur le téléphone.
 */
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *keypad_note;
static char imei_shown[40], imei_line[96];
static uint32_t imei_asked_at;

static uint32_t now_ms;
static uint32_t zmc_now_ms(void) { return now_ms; }
static int redraws;
static void want_redraw(void) { redraws++; }
static const char *zt_tr(const char *s) { return s; }

#include "ztphone-imei.inc"

int main(int argc, char **argv)
{
	if (argc != 3 || strcmp(argv[1], "take")) {
		fprintf(stderr, "usage : test-modem-ztphone-imei take MS\n");
		return 2;
	}
	imei_asked_at = 1;
	now_ms = (uint32_t)strtoul(argv[2], NULL, 10);
	imei_take();
	char path[160];
	imei_path(path, sizeof(path));
	printf("shown=[%s] note=[%s] asked=%u redraws=%d left=%d\n", imei_shown, keypad_note ? keypad_note : "",
	       (unsigned)imei_asked_at, redraws, faccessat(AT_FDCWD, path, F_OK, AT_SYMLINK_NOFOLLOW) == 0);
	note_clear();
	printf("after shown=[%s] line=[%s] note=[%s] asked=%u\n", imei_shown, imei_line,
	       keypad_note ? keypad_note : "", (unsigned)imei_asked_at);
	return 0;
}
