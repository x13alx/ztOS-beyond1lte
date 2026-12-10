/*
 * test-ztos-sounds-charger : le son du câble de ztos-sounds, system/charger.wav,
 * ou pip.wav à sa place (correctif 0044 de ztMETRO, ztOS 0.5, branche
 * interface-05).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06.
 * Licence : GPL-2.0-or-later, comme sounds/ztos-sounds.c qu'il inclut.
 *
 * Compilé par scripts/test-ztmetro-patches.sh dans la racine arm64 (cible
 * zt-sons), à la place de sounds/ztos-sounds.c (qu'il inclut, son main
 * renommé). Argument : un dossier d'essai, où il fait trois dossiers de sons.
 * Le vrai load_sounds() est appelé quatre fois :
 *   - sur les sons de la racine (/usr/local/share/sounds/ztos : pip.wav et
 *     choix/son02.wav, pas de charger.wav) : le son 23 est son02 (0049) ;
 *   - sur un dossier avec pip.wav seul : le son 23 est le pip (les mêmes
 *     échantillons) ;
 *   - sur un dossier avec un charger.wav valable (PCM 16 bits mono, 44 100 Hz,
 *     1,5 s, écrit ici) : le son 23 est le sien, pas le pip, et entier ;
 *   - sur un dossier où charger.wav n'est pas un WAV : le pip.
 * Corrigé le 2026-12-06 (relevé par la branche sons-05 ; décision de x13alx : un
 * son du système est joué en entier, quelle que soit sa durée) : le son 23
 * n'est plus rangé avec les touches du clavier téléphonique (coupées à 150 ms,
 * l'une arrêtant l'autre). Contrôlé ici : 1,5 s chargée entière ; les touches
 * (10 à 21) et le déclencheur (22) toujours coupés ; une touche n'arrête pas
 * le son du câble, une touche arrête toujours la précédente (trigger_voice).
 * Complété le 2026-12-06 (0049) : 26 sons ; sans config ni choix/son02.wav, le
 * son du câble reste charger.wav, puis le pip, comme ci-dessus.
 * Corrigé le 2026-12-06 (branche tests-051) : la racine a maintenant les sons
 * de sons-05, dont choix/son02.wav, que 0049 prend par défaut pour le câble.
 * Sur la racine, le son 23 attendu est donc son02 ; le cas « sans charger.wav :
 * le pip » passe dans un troisième dossier d'essai (sans/, pip.wav seul), qui
 * ne dépend plus de la racine. 11 contrôles.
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

/* N échantillons de PCM 16 bits mono à 44 100 Hz, un carré */
static void write_wav(const char *path, unsigned n) {
	FILE *f = fopen(path, "wb");
	if (!f) return;
	fwrite("RIFF", 1, 4, f); put32(f, 36 + n * 2); fwrite("WAVE", 1, 4, f);
	fwrite("fmt ", 1, 4, f); put32(f, 16); put16(f, 1); put16(f, 1); put32(f, 44100); put32(f, 88200);
	put16(f, 2); put16(f, 16);
	fwrite("data", 1, 4, f); put32(f, n * 2);
	for (unsigned i = 0; i < n; i++) put16(f, (i / 50) % 2 ? 8000 : (unsigned)(65536 - 8000));
	fclose(f);
}

static void copy(const char *from, const char *to) {
	FILE *a = fopen(from, "rb"), *b = fopen(to, "wb");
	char buf[8192];
	size_t n;
	while (a && b && (n = fread(buf, 1, sizeof(buf), a)) > 0) fwrite(buf, 1, n, b);
	if (a) fclose(a);
	if (b) fclose(b);
}

static void reset(void) {
	memset(sounds, 0, sizeof(sounds));	/* (les échantillons d'avant, laissés : un essai) */
}

int main(int argc, char **argv) {
	if (argc != 2) {
		fprintf(stderr, "usage: test-ztos-sounds-charger DOSSIER\n");
		return 2;
	}
	char good[600], bad[600], none[600], path[700];
	static const char *const root = "/usr/local/share/sounds/ztos";

	reset();
	sounds_dir = root;
	load_sounds();
	verdict(sounds[SOUND_PIP].pcm != NULL, "racine : pip.wav chargé");
	verdict(sounds[22].pcm != NULL, "racine : shutter.wav (22) toujours chargé");
	/* (0049) la racine a choix/son02.wav, le son du câble par défaut : le son
	 * 23 est le sien (relu à part, mêmes trames), pas le pip */
	const int16_t *pcm23 = sounds[SOUND_CHARGER].pcm;
	size_t frames23 = sounds[SOUND_CHARGER].frames;
	sounds[SOUND_CHARGER] = (struct sound){ NULL, 0 };
	load_sound_from(SOUND_CHARGER, "choix/son02.wav");
	verdict(pcm23 && pcm23 != sounds[SOUND_PIP].pcm && sounds[SOUND_CHARGER].pcm &&
		sounds[SOUND_CHARGER].frames == frames23,
		"racine, sans charger.wav : le son 23 est choix/son02.wav (défaut de 0049), pas le pip");

	snprintf(good, sizeof(good), "%s/bon", argv[1]);
	snprintf(bad, sizeof(bad), "%s/mauvais", argv[1]);
	snprintf(none, sizeof(none), "%s/sans", argv[1]);
	for (int k = 0; k < 3; k++) {
		const char *d = k == 2 ? none : k ? bad : good;
		mkdir(d, 0755);
		snprintf(path, sizeof(path), "%s/system", d);
		mkdir(path, 0755);
		char pip[300];
		snprintf(pip, sizeof(pip), "%s/system/pip.wav", root);
		snprintf(path, sizeof(path), "%s/system/pip.wav", d);
		copy(pip, path);
		snprintf(path, sizeof(path), "%s/system/charger.wav", d);
		if (k == 2) {
			/* sans/ : pip.wav seul, ni charger.wav ni choix/ */
		} else if (k) {
			FILE *f = fopen(path, "w");
			if (f) { fputs("pas un WAV\n", f); fclose(f); }
		} else {
			write_wav(path, 66150);	/* 1,5 s */
			/* une touche (11) et le déclencheur (22) d'une seconde chacun :
			 * la racine n'a pas de sons du clavier téléphonique */
			snprintf(path, sizeof(path), "%s/system/shutter.wav", d);
			write_wav(path, 44100);
			snprintf(path, sizeof(path), "%s/phone", d);
			mkdir(path, 0755);
			snprintf(path, sizeof(path), "%s/phone/dtmf1.wav", d);
			write_wav(path, 44100);
		}
	}

	reset();
	sounds_dir = good;
	load_sounds();
	/* 66 150 échantillons à 44 100 Hz (1,5 s) : 72 000 à 48 000 Hz, pas les
	 * 7200 (150 ms) des touches */
	verdict(sounds[SOUND_CHARGER].pcm && sounds[SOUND_CHARGER].pcm != sounds[SOUND_PIP].pcm &&
		sounds[SOUND_CHARGER].frames == 72000,
		"charger.wav valable de 1,5 s (44 100 Hz mono) : le sien, entier, 72 000 trames à 48 kHz");
	/* les touches et le déclencheur, comme avant : une seconde coupée à 150 ms */
	verdict(sounds[SOUND_DTMF + 1].pcm && sounds[SOUND_DTMF + 1].frames == DTMF_FRAMES &&
		sounds[22].pcm && sounds[22].frames == DTMF_FRAMES,
		"une touche (11) et le déclencheur (22) d'une seconde : coupés à 150 ms, comme avant");

	reset();
	sounds_dir = bad;
	load_sounds();
	verdict(sounds[SOUND_CHARGER].pcm && sounds[SOUND_CHARGER].pcm == sounds[SOUND_PIP].pcm,
		"charger.wav illisible : le pip à sa place");

	reset();
	sounds_dir = none;
	load_sounds();
	verdict(sounds[SOUND_CHARGER].pcm && sounds[SOUND_CHARGER].pcm == sounds[SOUND_PIP].pcm &&
		sounds[SOUND_CHARGER].frames == sounds[SOUND_PIP].frames,
		"sans charger.wav ni choix/son02.wav : le son 23 est le pip");

	/* (0049 : 26 sons, le démarrage et le carillon après le câble) */
	verdict(SOUNDS == 26 && !strcmp(files[SOUND_CHARGER], "system/charger.wav"), "son 23 : system/charger.wav, 26 sons (0049)");

	verdict(KEY_TONE(SOUND_DTMF) && KEY_TONE(21) && KEY_TONE(22) && !KEY_TONE(SOUND_CHARGER) && !KEY_TONE(SOUND_PIP),
		"le groupe coupé : 10 à 22, sans le son 23");

	/* une touche n'arrête pas le son du câble ; elle arrête la précédente */
	memset(voices, 0, sizeof(voices));
	trigger_voice(SOUND_CHARGER, 100);
	trigger_voice(SOUND_DTMF + 1, 100);
	int charger_on = 0, keys_on = 0;
	for (int i = 0; i < VOICES; i++) {
		if (voices[i].active && voices[i].sound == SOUND_CHARGER) charger_on++;
		if (voices[i].active && KEY_TONE(voices[i].sound)) keys_on++;
	}
	verdict(charger_on == 1 && keys_on == 1, "son du câble puis une touche : les deux jouent");
	trigger_voice(SOUND_DTMF + 2, 100);
	trigger_voice(22, 100);
	charger_on = keys_on = 0;
	int last = -1;
	for (int i = 0; i < VOICES; i++) {
		if (voices[i].active && voices[i].sound == SOUND_CHARGER) charger_on++;
		if (voices[i].active && KEY_TONE(voices[i].sound)) { keys_on++; last = voices[i].sound; }
	}
	verdict(charger_on == 1 && keys_on == 1 && last == 22,
		"deux touches puis le déclencheur : un seul de ce groupe à la fois, le câble joue toujours");
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}
