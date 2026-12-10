/*
 * test-ztos-sounds-choix : les sons choisis dans Paramètres, lus par ztos-sounds
 * (correctif 0049 de ztMETRO, ztOS 0.5, branche interface-05).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06.
 * Licence : GPL-2.0-or-later, comme sounds/ztos-sounds.c qu'il inclut.
 *
 * Compilé par scripts/test-ztmetro-patches.sh dans la racine arm64 (cible
 * zt-sons-choix), à la place de sounds/ztos-sounds.c (qu'il inclut, son main
 * renommé). Argument : un dossier d'essai. Les fichiers des choix y sont de
 * faux WAV au format accepté (PCM 16 bits ; 44 100 Hz mono et 48 000 Hz
 * stéréo), chacun d'une longueur à lui pour les reconnaître ; aucune durée
 * des vrais sons (branche sons-05) n'est supposée.
 * Contrôlé, avec le vrai load_sounds()/load_choices() et une fausse config :
 *   - sans config : notification = notify.wav, câble = son02, démarrage =
 *     son03, carillon = notify.wav ;
 *   - config son04 / son04 / son05 : les siens ;
 *   - « none » : pas de son de démarrage (le datagramme serait ignoré) ;
 *   - une valeur inconnue (un chemin) : le défaut ;
 *   - fichiers des choix absents : notify.wav, charger.wav (sinon le pip),
 *     le carillon pour le démarrage ;
 *   - « reload » sur la prise (le vrai tap()) : les choix relus, une voix
 *     qui jouait un son rechargé arrêtée, les autres non ;
 *   - le carillon reste notify.wav quand la notification est son02 ;
 *   - « sounds-ready » écrit sur ztmetro.ctl (tell_ready).
 * Sortie : « OK … » ou « KO … », code 0 seulement si tout est OK.
 */
#define main ztos_sounds_main
#include "../ztos-sounds.c"
#undef main

static int ok, ko;
static void verdict(bool good, const char *what) {
	printf("%s  %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}

static void put16(FILE *f, unsigned v) { fputc(v & 255, f); fputc(v >> 8 & 255, f); }
static void put32(FILE *f, uint32_t v) { put16(f, v & 0xffff); put16(f, v >> 16); }

/* N trames de PCM 16 bits, RATE Hz, CH voies : un carré */
static void write_wav(const char *path, unsigned n, unsigned rate, unsigned ch) {
	FILE *f = fopen(path, "wb");
	if (!f) return;
	fwrite("RIFF", 1, 4, f); put32(f, 36 + n * 2 * ch); fwrite("WAVE", 1, 4, f);
	fwrite("fmt ", 1, 4, f); put32(f, 16); put16(f, 1); put16(f, ch); put32(f, rate); put32(f, rate * 2 * ch);
	put16(f, 2 * ch); put16(f, 16);
	fwrite("data", 1, 4, f); put32(f, n * 2 * ch);
	for (unsigned i = 0; i < n * ch; i++) put16(f, (i / 50) % 2 ? 8000 : (unsigned)(65536 - 8000));
	fclose(f);
}

static void config(const char *path, const char *text) {
	FILE *f = fopen(path, "w");
	if (f) { fputs(text, f); fclose(f); }
}

static void reset(void) {
	memset(sounds, 0, sizeof(sounds));	/* (les échantillons d'avant, laissés : un essai) */
	memset(voices, 0, sizeof(voices));
}

/* trames à 48 kHz pour N trames à RATE Hz, comme load_sound_from */
static size_t at48(size_t n, unsigned rate) { return (n * RATE + rate - 1) / rate; }

int main(int argc, char **argv) {
	if (argc != 2) {
		fprintf(stderr, "usage: test-ztos-sounds-choix DOSSIER\n");
		return 2;
	}
	char d[600], path[700], cfg[500];	/* (cfg : la place de choices_path) */
	snprintf(d, sizeof(d), "%s/sons", argv[1]);
	mkdir(argv[1], 0755);
	mkdir(d, 0755);
	snprintf(path, sizeof(path), "%s/system", d); mkdir(path, 0755);
	snprintf(path, sizeof(path), "%s/choix", d); mkdir(path, 0755);
	/* chaque son d'une longueur à lui ; mono 44,1 kHz, ou stéréo 48 kHz */
	static const struct { const char *name; unsigned n, rate, ch; } w[] = {
		{ "system/notify.wav", 4410, 44100, 1 }, { "system/pip.wav", 2205, 44100, 1 },
		{ "system/charger.wav", 8820, 44100, 1 },
		{ "choix/son02.wav", 12000, 48000, 2 }, { "choix/son03.wav", 24000, 48000, 2 },
		{ "choix/son04.wav", 13230, 44100, 1 }, { "choix/son05.wav", 30000, 48000, 2 },
	};
	size_t len[7];
	for (int i = 0; i < 7; i++) {
		snprintf(path, sizeof(path), "%s/%s", d, w[i].name);
		write_wav(path, w[i].n, w[i].rate, w[i].ch);
		len[i] = at48(w[i].n, w[i].rate);
	}
	enum { NOTIFY, PIP, CHARGER, S02, S03, S04, S05 };
	sounds_dir = d;
	snprintf(cfg, sizeof(cfg), "%s/config", argv[1]);

	/* sans config (le chemin vide, comme l'essai de 0044) : les défauts */
	reset();
	choices_path[0] = 0;
	load_sounds();
	verdict(SOUNDS == 26 && !strcmp(files[SOUND_BOOT], "choix/son03.wav") && !strcmp(files[SOUND_CHIME], "system/notify.wav"),
		"26 sons ; 24 : choix/son03.wav ; 25 : system/notify.wav");
	verdict(sounds[SOUND_NOTIFY].frames == len[NOTIFY], "sans config : notification = notify.wav");
	verdict(sounds[SOUND_CHARGER].frames == len[S02], "sans config : câble = son02 (48 kHz stéréo, entier)");
	verdict(sounds[SOUND_BOOT].frames == len[S03], "sans config : démarrage = son03, entier");
	verdict(sounds[SOUND_CHIME].frames == len[NOTIFY], "carillon = notify.wav");

	/* la config de Paramètres, comme config_save l'écrit */
	reset();
	snprintf(choices_path, sizeof(choices_path), "%s", cfg);
	config(cfg, "accent = cobalt\ncable_sound = son04\nnotify_sound = son04\nboot_sound = son05\n");
	load_sounds();
	verdict(sounds[SOUND_NOTIFY].frames == len[S04], "notify_sound = son04 : le sien (44,1 kHz mono)");
	verdict(sounds[SOUND_CHARGER].frames == len[S04], "cable_sound = son04 : le sien");
	verdict(sounds[SOUND_BOOT].frames == len[S05], "boot_sound = son05 : le sien, entier");
	verdict(sounds[SOUND_CHIME].frames == len[NOTIFY], "notification son04 : le carillon reste notify.wav");

	reset();
	config(cfg, "boot_sound = none\nnotify_sound = notify\n");
	load_sounds();
	verdict(!sounds[SOUND_BOOT].pcm && sounds[SOUND_CHIME].frames == len[NOTIFY],
		"boot_sound = none : pas de son 24 (le shell joue le carillon, 25)");
	verdict(sounds[SOUND_NOTIFY].frames == len[NOTIFY], "notify_sound = notify : notify.wav");

	reset();
	config(cfg, "cable_sound = ../../etc/passwd\nnotify_sound = son03\nboot_sound=son05\n");
	load_sounds();
	verdict(sounds[SOUND_CHARGER].frames == len[S02] && sounds[SOUND_NOTIFY].frames == len[NOTIFY],
		"valeurs inconnues (un chemin, son03 pour la notification) : les défauts");
	verdict(sounds[SOUND_BOOT].frames == len[S05], "« boot_sound=son05 » sans espaces : lu");

	/* les fichiers des choix pas encore là (sons-05) : leur dossier mis de côté */
	char hide[700];
	snprintf(path, sizeof(path), "%s/choix", d);
	snprintf(hide, sizeof(hide), "%s/choix-cache", d);
	rename(path, hide);
	reset();
	config(cfg, "cable_sound = son04\nnotify_sound = son02\nboot_sound = son03\n");
	load_sounds();
	verdict(sounds[SOUND_NOTIFY].frames == len[NOTIFY], "son02 absent : la notification reste notify.wav");
	verdict(sounds[SOUND_CHARGER].frames == len[CHARGER], "son04 absent : le câble est charger.wav (0044)");
	verdict(sounds[SOUND_BOOT].pcm && sounds[SOUND_BOOT].pcm == sounds[SOUND_CHIME].pcm,
		"son03 absent : le démarrage est le carillon (mêmes échantillons)");
	snprintf(path, sizeof(path), "%s/system/charger.wav", d);
	unlink(path);
	reset();
	load_sounds();
	verdict(sounds[SOUND_CHARGER].pcm && sounds[SOUND_CHARGER].pcm == sounds[SOUND_PIP].pcm,
		"ni son04 ni charger.wav : le pip (0044)");
	/* relu deux fois : rien des sons prêtés (pip, carillon) n'est libéré */
	load_choices();
	verdict(sounds[SOUND_PIP].pcm && sounds[SOUND_CHIME].pcm && sounds[SOUND_CHARGER].pcm == sounds[SOUND_PIP].pcm &&
		sounds[SOUND_BOOT].pcm == sounds[SOUND_CHIME].pcm, "relu : le pip et le carillon gardés, toujours prêtés");
	snprintf(path, sizeof(path), "%s/choix", d);
	rename(hide, path);
	snprintf(path, sizeof(path), "%s/system/charger.wav", d);
	write_wav(path, w[CHARGER].n, w[CHARGER].rate, w[CHARGER].ch);

	/* « reload » sur la prise, par le vrai tap() */
	reset();
	config(cfg, "cable_sound = son02\nnotify_sound = notify\nboot_sound = son03\n");
	load_sounds();
	int sv[2];
	if (socketpair(AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK, 0, sv) != 0) { perror("socketpair"); return 2; }
	voices[0] = (struct voice){ SOUND_CHARGER, 10, 1.0, 1, true };
	voices[1] = (struct voice){ SOUND_PIP, 10, 1.0, 2, true };
	config(cfg, "cable_sound = son04\nnotify_sound = son02\nboot_sound = none\n");
	if (send(sv[0], "reload", 6, 0) != 6) perror("send");
	tap(NULL, NULL, sv[1], 0, NULL);
	verdict(sounds[SOUND_CHARGER].frames == len[S04] && sounds[SOUND_NOTIFY].frames == len[S02] && !sounds[SOUND_BOOT].pcm,
		"« reload » : son04, son02, aucun ; relus sans relancer");
	verdict(!voices[0].active && voices[1].active, "« reload » : le son du câble qui jouait s'arrête, le pip non");
	/* un « reload » coupé ou plus long n'est pas un ordre */
	config(cfg, "cable_sound = son02\n");
	if (send(sv[0], "reloa", 5, 0) != 5 || send(sv[0], "reloads", 7, 0) != 7) perror("send");
	tap(NULL, NULL, sv[1], 0, NULL);
	verdict(sounds[SOUND_CHARGER].frames == len[S04], "« reloa » et « reloads » : rien relu");
	close(sv[0]);
	close(sv[1]);

	/* « sounds-ready » vers le shell (une fifo à la place de ztmetro.ctl) */
	snprintf(ctl_path, sizeof(ctl_path), "%s/ztmetro.ctl", argv[1]);
	unlink(ctl_path);
	char got[64] = "";
	if (mkfifo(ctl_path, 0600) == 0) {
		int r = open(ctl_path, O_RDONLY | O_NONBLOCK);
		tell_ready();
		ssize_t n = r >= 0 ? read(r, got, sizeof(got) - 1) : -1;
		if (n > 0) got[n] = 0;
		if (r >= 0) close(r);
	}
	verdict(!strcmp(got, "sounds-ready\n"), "tell_ready : « sounds-ready » sur ztmetro.ctl");
	unlink(ctl_path);
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}
