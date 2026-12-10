/*
 * test-ztsettings-volume : un curseur de volume de Paramètres, lâché, joue son
 * son au nouveau niveau (correctif 0035 de ztMETRO, ztOS 0.5, branche
 * interface-05).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06.
 * Licence : GPL-2.0-or-later, comme settings/ztsettings.c qu'il inclut.
 *
 * Compilé par scripts/test-ztmetro-patches.sh dans la racine arm64, à la place
 * de settings/ztsettings.c (qu'il inclut, son main renommé), avec le cœur.
 * Argument : un dossier d'essai. Il y met un faux pw-play et un faux pactl
 * (en tête du PATH) qui notent leurs arguments dans <dossier>/journal ; le
 * faux pw-play dure 10 s et note « arrêté » s'il reçoit SIGTERM. HOME est le
 * dossier d'essai. Le vrai slide() est appelé :
 *   - curseur des médias déplacé (done faux) : rien n'est joué ;
 *   - lâché à 40 : pactl à 40 %, PUIS pw-play à 1.00 sur notify.wav ;
 *   - le son coupé au bout de 3 s (timeout) : pas encore à 2,5 s, fait à 4,5 s ;
 *   - lâché à 70, puis de nouveau à 80 avant la fin : le premier son est
 *     arrêté, pactl à 80 %, pw-play de nouveau ;
 *   - curseur de la sonnerie repris (done faux) : le son en cours est arrêté ;
 *   - sonnerie lâchée, sans sonnerie dans la racine (ztos-media pas
 *     téléchargé) : rien n'est joué, rien ne plante ; ring_vol enregistré.
 * Sortie : « OK … » ou « KO … », code 0 seulement si tout est OK.
 */
#define main ztsettings_main
#include "../ztsettings.c"
#undef main

static int ok, ko;
static char journal[600];
static void verdict(bool good, const char *what) {
	printf("%s  %s\n", good ? "OK" : "KO", what);
	if (good) {
		ok++;
	} else {
		ko++;
	}
}

static void ecrire(const char *path, const char *text, mode_t mode) {
	FILE *f = fopen(path, "w");
	if (f) {
		fputs(text, f);
		fclose(f);
	}
	chmod(path, mode);
}

/* le journal des faux programmes, tel quel */
static void lire(char *out, size_t size) {
	out[0] = 0;
	FILE *f = fopen(journal, "r");
	if (f) {
		size_t n = fread(out, 1, size - 1, f);
		out[n] = 0;
		fclose(f);
	}
}
static void vider(void) {
	ecrire(journal, "", 0644);
}
/* attend que le journal contienne `what` (2 s au plus) */
static bool attendre(const char *what) {
	char text[4096];
	for (int i = 0; i < 200; i++) {
		lire(text, sizeof(text));
		if (strstr(text, what)) {
			return true;
		}
		usleep(10000);
	}
	return false;
}

int main(int argc, char **argv) {
	if (argc != 2) {
		fprintf(stderr, "usage: test-ztsettings-volume DOSSIER\n");
		return 2;
	}
	const char *d = argv[1];
	char path[600], bin[600], text[4096];
	snprintf(bin, sizeof(bin), "%s/bin", d);
	mkdir(bin, 0755);
	snprintf(path, sizeof(path), "%s/.config", d);
	mkdir(path, 0755);
	snprintf(path, sizeof(path), "%s/.config/ztmetro", d);
	mkdir(path, 0755);
	snprintf(journal, sizeof(journal), "%s/journal", d);
	char script[1600];
	snprintf(script, sizeof(script),
		"#!/bin/sh\ntrap 'echo \"pw-play arrêté\" >> %s; exit 0' TERM\n"
		"echo \"pw-play $*\" >> %s\nsleep 10 & wait\necho \"pw-play fini\" >> %s\n", journal, journal, journal);
	snprintf(path, sizeof(path), "%s/pw-play", bin);
	ecrire(path, script, 0755);
	snprintf(script, sizeof(script), "#!/bin/sh\necho \"pactl $*\" >> %s\n", journal);
	snprintf(path, sizeof(path), "%s/pactl", bin);
	ecrire(path, script, 0755);
	char env[1200];
	snprintf(env, sizeof(env), "%s:%s", bin, getenv("PATH") ? getenv("PATH") : "/usr/bin");
	setenv("PATH", env, 1);
	setenv("HOME", d, 1);
	vider();

	slide(ACT_MEDIA_VOL_STEP, 30, false);
	usleep(300000);
	lire(text, sizeof(text));
	verdict(!text[0], "médias déplacé (done faux) : rien n'est joué");

	slide(ACT_MEDIA_VOL_STEP, 40, true);
	bool joue = attendre("pw-play --volume 1.00 " ZT_MEDIA_SAMPLE);
	lire(text, sizeof(text));
	char *pactl = strstr(text, "pactl set-sink-volume @DEFAULT_SINK@ 40%"), *play = strstr(text, "pw-play");
	verdict(joue && pactl && play && pactl < play, "médias lâché à 40 : pactl à 40 %, puis notify.wav à 1.00");
	verdict(app.media_vol == 40, "médias : media_vol vaut 40");
	usleep(2300000);	/* (le son a commencé il y a au moins 2,5 s, au plus 2,5 s + l'attente) */
	lire(text, sizeof(text));
	verdict(!strstr(text, "pw-play arrêté"), "son d'essai : pas encore coupé à 2,5 s");
	usleep(2000000);
	lire(text, sizeof(text));
	verdict(strstr(text, "pw-play arrêté") && !strstr(text, "pw-play fini"), "son d'essai : coupé au bout de 3 s (fait à 4,5 s)");

	vider();
	slide(ACT_MEDIA_VOL_STEP, 70, true);
	attendre("pw-play --volume");
	slide(ACT_MEDIA_VOL_STEP, 80, true);
	bool arrete = attendre("pw-play arrêté");
	joue = attendre("pactl set-sink-volume @DEFAULT_SINK@ 80%");
	lire(text, sizeof(text));
	char *stop = strstr(text, "pw-play arrêté"), *p80 = strstr(text, "80%");
	verdict(arrete && joue && stop < p80, "lâché de nouveau à 80 : le premier son arrêté, puis pactl à 80 %");
	verdict(attendre("@DEFAULT_SINK@ 80%\npw-play --volume 1.00"), "lâché à 80 : notify.wav rejoué");

	vider();
	slide(ACT_RING_VOL_STEP, 50, false);
	lire(text, sizeof(text));
	verdict(strstr(text, "pw-play arrêté") != NULL, "sonnerie reprise (done faux) : le son en cours arrêté");
	verdict(ringtone_preview == 0, "sonnerie reprise : plus aucun son en cours");

	vider();
	char ring[80], ring_path[512];
	ringtone_selected(ring, sizeof(ring));
	zt_ringtone_file(ring, ring_path, sizeof(ring_path));
	slide(ACT_RING_VOL_STEP, 60, true);
	usleep(500000);
	lire(text, sizeof(text));
	if (ring_path[0]) {
		char want[600];
		snprintf(want, sizeof(want), "pw-play --volume 0.60 %s", ring_path);
		verdict(attendre(want), "sonnerie lâchée à 60 : la sonnerie choisie à 0.60");
	} else {
		verdict(!text[0] && ringtone_preview == 0,
			"sonnerie lâchée, aucune sonnerie dans la racine : rien n'est joué");
	}
	verdict(app.ring_vol == 60, "sonnerie : ring_vol vaut 60");
	snprintf(path, sizeof(path), "%s/.config/ztmetro/config", d);
	FILE *f = fopen(path, "r");
	bool saved = false;
	char line[256];
	while (f && fgets(line, sizeof(line), f)) {
		saved |= !strcmp(line, "ring_volume = 60\n");
	}
	if (f) {
		fclose(f);
	}
	verdict(saved, "sonnerie : « ring_volume = 60 » enregistré");
	ringtone_stop();
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}
