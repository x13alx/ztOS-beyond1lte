#!/bin/bash
# test-notifyd-0405.sh NOTIFYD [avant|apres] : ztnotifyd.c inclus en entier (sd-bus remplacé
# par un en-tête vide), et ce qui part vers le tube du shell observé.
set -euo pipefail
# Écrit pour ztOS beyond1lte, shell 4 de la 0.6, 2026-12-14 (correctif ztMETRO 0405).
# Appelé par scripts/test-accueil-06.sh (« apres ») ; « avant » sur une copie de
# ztnotifyd.c sans 0405 montre le défaut (une ligne « launch reboot » part au shell).
src=$1 quand=${2:-avant}
T=$(mktemp -d)
trap 'rm -rf --one-file-system "${T:?}"' EXIT
mkdir -p "$T/inc/systemd"
cat > "$T/inc/systemd/sd-bus.h" <<'H'
#include <stdint.h>
typedef struct sd_bus sd_bus;
typedef struct sd_bus_message sd_bus_message;
typedef struct { int unused; } sd_bus_error;
typedef struct { int unused; } sd_bus_vtable;
#define SD_BUS_VTABLE_START(f) { 0 }
#define SD_BUS_METHOD(...) { 0 }
#define SD_BUS_SIGNAL(...) { 0 }
#define SD_BUS_VTABLE_END { 0 }
#define SD_BUS_VTABLE_UNPRIVILEGED 0
#define SD_BUS_NAME_REPLACE_EXISTING 1
#define SD_BUS_NAME_ALLOW_REPLACEMENT 2
static inline int sd_bus_message_read(sd_bus_message *m, const char *t, ...) { return -1; }
static inline int sd_bus_reply_method_return(sd_bus_message *m, const char *t, ...) { return -1; }
static inline int sd_bus_message_skip(sd_bus_message *m, const char *t) { return -1; }
static inline int sd_bus_message_enter_container(sd_bus_message *m, char c, const char *t) { return -1; }
static inline int sd_bus_message_peek_type(sd_bus_message *m, char *c, const char **t) { return -1; }
static inline int sd_bus_message_exit_container(sd_bus_message *m) { return -1; }
static inline int sd_bus_open_user(sd_bus **b) { return -1; }
static inline int sd_bus_add_object_vtable(sd_bus *b, void *s, const char *p, const char *i, const sd_bus_vtable *v, void *u) { return -1; }
static inline int sd_bus_request_name(sd_bus *b, const char *n, unsigned long long f) { return -1; }
static inline int sd_bus_add_match(sd_bus *b, void *s, const char *m, void *cb, void *u) { return -1; }
static inline int sd_bus_process(sd_bus *b, void *r) { return -1; }
static inline sd_bus *sd_bus_unref(sd_bus *b) { return 0; }
static inline int sd_bus_get_fd(sd_bus *b) { return -1; }
static inline int sd_bus_get_events(sd_bus *b) { return 0; }
static inline int sd_bus_get_timeout(sd_bus *b, uint64_t *u) { return -1; }
H
cat > "$T/essai.c" <<C
#define main ztnotifyd_main
#include "$src"
#undef main
static char ctl[512];
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0405, $quand : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
/* the lines that went to the shell since the last call */
static int lines(char out[][1200], int max) {
	FILE *f = fopen(ctl, "r");
	int n = 0;
	while (f && n < max && fgets(out[n], 1200, f)) {
		out[n][strcspn(out[n], "\n")] = 0;
		n++;
	}
	if (f) fclose(f);
	truncate(ctl, 0);
	return n;
}
static bool starts(char l[][1200], int n, const char *word) {
	for (int i = 0; i < n; i++) if (!strncmp(l[i], word, strlen(word))) return true;
	return false;
}
int main(void) {
	char dir[] = "/tmp/zt-0405.XXXXXX";
	runtime_dir = mkdtemp(dir);
	snprintf(ctl, sizeof(ctl), "%s/ztmetro.ctl", runtime_dir);
	close(open(ctl, O_CREAT | O_WRONLY, 0600));
	static char l[16][1200];
	/* 1. a player whose album art is a file named with a newline in it */
	signal_player("vlc", "Playing", "Titre", "Artiste", "", "file:///tmp/pochette%0Alaunch%20reboot%0A.png");
	int n = lines(l, 16);
	printf("     lignes vers le shell : %d", n);
	for (int i = 0; i < n; i++) printf(" [%.70s]", l[i]);
	printf("\n");
	t(n == 1 && !strncmp(l[0], "signal vlc|", 11), "pochette au nom piégé : une seule ligne « signal »");
	t(!starts(l, n, "launch"), "pochette au nom piégé : aucune ligne « launch »");
	t(n == 1 && !strstr(l[0], "|image="), "pochette au nom piégé : pas d'image (le chemin n'est pas changé en un autre)");
	signal_player("vlc", "Playing", "Titre", "Artiste", "", "file:///tmp/pochette%20bleue.png");
	n = lines(l, 16);
	t(n == 1 && strstr(l[0], "|image=/tmp/pochette bleue.png"), "pochette ordinaire : gardée");
	/* 2. a push line longer than the buffer, its end a whole event */
	int p[2];
	if (pipe(p)) return 1;
	fcntl(p[0], F_SETFL, O_NONBLOCK);
	push_pipe = fdopen(p[0], "r");
	static char big[9000];
	memset(big, 'a', 8400);
	strcpy(big + 8400, "{\"event\":\"message\",\"title\":\"faux\",\"message\":\"vient de la fin\"}\n");
	strcat(big, "{\"event\":\"message\",\"title\":\"vrai\",\"message\":\"suivant\"}\n");
	if (write(p[1], big, strlen(big)) < 0) return 1;
	close(p[1]);
	for (int i = 0; i < 8 && push_pipe; i++) push_readable();
	n = lines(l, 16);
	printf("     lignes vers le shell : %d", n);
	for (int i = 0; i < n; i++) printf(" [%.50s]", l[i]);
	printf("\n");
	t(!starts(l, n, "notify Push|faux"), "push trop long : sa fin n'est pas un événement");
	t(n == 1 && !strcmp(l[0], "notify Push|vrai|suivant"), "push : seule la ligne suivante passe, rien de la longue");
#ifdef APRES
	/* 3. the media line, each field on its own (0405 only: before, the
	 * fields were joined with "|" inside media_look, which runs playerctl) */
	char out[400];
	media_out(out, sizeof(out), "Playing", "Gnossienne | n° 1", "Satie", "vlc");
	t(!strcmp(out, "media Playing|Gnossienne / n° 1|Satie|vlc"), "titre avec « | » : le lecteur reste « vlc »");
	media_out(out, sizeof(out), "Playing", "a\nlaunch reboot", "b\x1f" "c", "vlc");
	t(!strchr(out, '\n') && !strchr(out, '\x1f'), "titre avec saut de ligne : aucun caractère de contrôle ne sort");
	/* 4. (suite 1) a D-Bus notification's fields (method_notify: clean):
	 * a summary or a body sent by any program of the session */
	char f[200];
	clean(f, sizeof(f), "Facture|payée\nlaunch reboot\r\tfin");
	t(!strchr(f, '|') && !strchr(f, '\n') && !strchr(f, '\r') && !strchr(f, '\t'),
		"notification D-Bus : ni « | » ni caractère de contrôle dans le champ");
#endif
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
d=""; [ "$quand" = apres ] && d=-DAPRES
gcc ${SANFLAGS:-} -std=gnu11 -w $d -I"$T/inc" -o "$T/essai" "$T/essai.c"
"$T/essai"
