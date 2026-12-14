/*
 * test-appel-sonnerie : la sonnerie et le vibreur d'un appel entrant, tels
 * que ztphone les lance (correctif ztMETRO 0120), essayés sur le PC, sans
 * cairo ni écran (scripts/test-appel-sonnerie.sh). Écrit pour ztOS
 * beyond1lte, 2026-12-13 (branche 053-appel, lot « appel entrant », A2).
 *
 * Le bloc de ztphone.c de « static pid_t loop_pid; » à la fin de call_sound
 * est extrait par le script dans ztphone-sonnerie.inc ; ici, seulement ce
 * qu'il demande au reste de ztphone (sample, state).
 *
 *   test-appel-sonnerie appel ETAT     call_sound() avec state = ETAT
 *   test-appel-sonnerie fin FICHIER    sound_play(FICHIER, false), un son de fin
 *
 * pw-play est celui du PATH (un faux, qui note ses arguments). Sortie :
 * « vibe=[motif fichier] » (le vibreur lancé, ou vide), après 400 ms ; puis
 * sound_stop().
 */
#define _GNU_SOURCE
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "zrnvibe.h"

static bool sample;
static char state[16] = "idle";

#include "ztphone-sonnerie.inc"

int main(int argc, char **argv)
{
	if (argc != 3 || (strcmp(argv[1], "appel") && strcmp(argv[1], "fin"))) {
		fprintf(stderr, "usage : test-appel-sonnerie appel ETAT | fin FICHIER\n");
		return 2;
	}
	if (!strcmp(argv[1], "appel")) {
		snprintf(state, sizeof(state), "%s", argv[2]);
		call_sound();
	} else {
		sound_play(argv[2], false);
	}
	struct timespec t = { 0, 400 * 1000 * 1000 };
	nanosleep(&t, NULL);
	printf("vibe=[%s]\n", vibe_playing);
	fflush(stdout);
	sound_stop();
	while (waitpid(-1, NULL, WNOHANG) > 0) {}
	return 0;
}
