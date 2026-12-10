/*
 * test-ztstore-refus : ce que le Store affiche quand `systemctl start` refuse
 * (correctif 0009 de ztMETRO, store/install.c).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-11-24.
 * Licence : GPL-2.0-or-later, comme store/install.c qu'il inclut.
 *
 * Compilé par scripts/test-ztmetro-patches.sh dans la racine arm64, avec le
 * reste du Store et le cœur. Un faux systemctl (premier dans PATH) répond
 * selon FAUX_SYSTEMCTL, comme le vrai :
 *   absent   « Failed to start U: Unit U not found. », code 5 (la 0.3)
 *   refuse   « Failed to start U: Access denied », code 4
 *   autre    « Failed to start U: Transaction is destructive. », code 1
 *   muet     rien, code 3
 * puis le message retenu (inst.error) est comparé à l'attendu, et le fichier
 * de systemctl.err doit être un fichier ordinaire en 0600.
 * Usage : test-ztstore-refus DOSSIER_DU_FAUX_SYSTEMCTL
 */
#include "../install.c"

#include <sys/stat.h>

static int ok, ko;
static void verdict(bool good, const char *what) {
	printf("%s  %s\n", good ? "OK" : "KO", what);
	if (good) {
		ok++;
	} else {
		ko++;
	}
}
static void rien(void) {}
static void fini(bool good) { (void)good; }

static void essai(const char *cas, const char *attendu) {
	setenv("FAUX_SYSTEMCTL", cas, 1);
	inst_clear();
	if (!inst_start("firefox", false, false)) {
		verdict(false, "inst_start");
		return;
	}
	for (int i = 0; i < 200 && inst.state == INST_RUNNING; i++) {
		usleep(50000);
		inst_tick();
	}
	char what[4900];
	snprintf(what, sizeof(what), "%s : « %s » (attendu « %s »)", cas, inst.error, attendu);
	verdict(inst.state == INST_FAILED && !strcmp(inst.error, attendu), what);
	struct stat sb;
	snprintf(what, sizeof(what), "%s : %s fichier ordinaire en 0600", cas, st.err_path);
	verdict(lstat(st.err_path, &sb) == 0 && S_ISREG(sb.st_mode) && (sb.st_mode & 0777) == 0600, what);
}

int main(int argc, char **argv) {
	if (argc < 2) {
		return 2;
	}
	char path[4096];
	snprintf(path, sizeof(path), "%s:%s", argv[1], getenv("PATH") ? getenv("PATH") : "/usr/bin");
	setenv("PATH", path, 1);
	inst_init(rien, fini);
	essai("absent", "the App Store's system service is missing from this system");
	essai("refuse", "not allowed: the password was not given, or it was refused");
	char autre[300];
	snprintf(autre, sizeof(autre), "the system refused: Failed to start ztstore-install@%s.service: Transaction is destructive.",
		user_name());
	essai("autre", autre);
	essai("muet", "the system refused (systemctl exit 3)");
	/* un lien laissé à la place du fichier n'est pas suivi */
	char cible[4300];
	snprintf(cible, sizeof(cible), "%s.cible", st.err_path);
	unlink(st.err_path);
	FILE *f = fopen(cible, "w");
	if (f) {
		fputs("intact\n", f);
		fclose(f);
	}
	if (symlink(cible, st.err_path) == 0) {
		essai("absent", "the App Store's system service is missing from this system");
		char *t = read_all(cible, NULL);
		verdict(t && !strcmp(t, "intact\n"), "un lien à la place de systemctl.err : sa cible n'est pas écrite");
		free(t);
	} else {
		verdict(false, "symlink");
	}
	printf("== %d OK, %d KO\n", ok, ko);
	return ko ? 1 : 0;
}
