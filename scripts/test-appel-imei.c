/*
 * test-appel-imei : *#06# et l'état du modem dans Téléphone (correctif
 * ztMETRO 0121), essayés sur le PC, sans cairo ni écran
 * (scripts/test-appel-imei.sh). Écrit pour ztOS beyond1lte, 2026-12-13
 * (branche 053-appel, demande de x13alx du 2026-12-13).
 *
 * Le bloc de ztphone.c de « #define IMEI_WAIT_MS » à dial (exclue) est
 * extrait par le script dans ztphone-imei.inc ; ici, seulement ce qu'il
 * demande au reste de ztphone. L'état est le vrai chemin de comm.h,
 * /run/ztoscorenetworking/status, et le tube /run/ztoscorenetworking.ctl :
 * le script les met dans un tmpfs sur /run, dans un espace de noms.
 *
 *   test-appel-imei code           *#06# tapé (imei_code)
 *   test-appel-imei attente MS     une attente commencée à 1 ms, lue à MS (imei_take)
 *
 * Sortie : « note=[…] shown=[…] line=[…] asked=0|1 sent=[…] », puis, après
 * la touche suivante (note_clear), « after shown=[…] line=[…] asked=0|1 ».
 * Les IMEI des essais sont inventés.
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
#include "comm.h"

static const char *keypad_note;
static char digits[40];
static char imei_shown[40], imei_line[96];
static uint32_t imei_asked_at;

static uint32_t now_ms;
static uint32_t zmc_now_ms(void) { return now_ms; }
static int redraws;
static void want_redraw(void) { redraws++; }
const char *zt_tr(const char *s) { return s; }

#include "ztphone-imei.inc"

int main(int argc, char **argv)
{
	if (argc != 3 || (strcmp(argv[1], "code") && strcmp(argv[1], "attente"))) {
		fprintf(stderr, "usage : test-appel-imei code - | attente MS\n");
		return 2;
	}
	/* le tube du démon, lu ici : ce que Téléphone y a écrit */
	int lu = open(MODEM_CTL, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (!strcmp(argv[1], "code")) {
		now_ms = 1000;
		imei_code();
	} else {
		imei_asked_at = 1;
		now_ms = (uint32_t)strtoul(argv[2], NULL, 10);
		imei_take();
	}
	char sent[128] = "";
	if (lu >= 0) {
		ssize_t n = read(lu, sent, sizeof(sent) - 1);
		sent[n > 0 ? n : 0] = 0;
		sent[strcspn(sent, "\n")] = 0;
		close(lu);
	}
	printf("note=[%s] shown=[%s] line=[%s] asked=%d sent=[%s]\n", keypad_note ? keypad_note : "",
	       imei_shown, imei_line, imei_asked_at != 0, sent);
	note_clear();
	printf("after shown=[%s] line=[%s] asked=%d\n", imei_shown, imei_line, imei_asked_at != 0);
	return 0;
}
