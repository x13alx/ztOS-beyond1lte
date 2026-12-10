/*
 * test-ztsettings-mdp : Paramètres efface le marqueur du mot de passe de
 * l'installation quand ztos-passwd réussit, et seulement alors (correctif
 * 0011 de ztMETRO, ztOS 0.4).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-11-24.
 * Licence : GPL-2.0-or-later, comme settings/ztsettings.c qu'il inclut.
 *
 * Compilé par scripts/test-ztmetro-patches.sh dans la racine arm64, à la place
 * de settings/ztsettings.c (qu'il inclut, son main renommé), avec le cœur.
 * HOME : un dossier d'essai. pw_ready(), le vrai code qui lit la réponse de
 * ztos-passwd, est appelé avec un enfant qui sort avec le code voulu (à la
 * place de ztos-passwd) et sa dernière ligne dans un tube :
 *   - échec (code 1) : le marqueur reste, la page dit « non modifié » ;
 *   - réussite (code 0) : le marqueur est effacé, « mot de passe modifié » ;
 *   - réussite sans marqueur : rien à effacer, pas d'erreur ;
 *   - réussite, marqueur impossible à effacer (un dossier non vide) : la page
 *     le dit.
 * Sortie : « OK … » ou « KO … », code 0 seulement si tout est OK.
 */
#define main ztsettings_main
#include "../ztsettings.c"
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

/* comme pw_save, sans ztos-passwd : un enfant qui sort avec CODE, et LIGNE
 * dans le tube que pw_ready lit */
static void reponse(int code, const char *ligne) {
	int out[2];
	if (pipe(out) != 0) {
		return;
	}
	pid_t pid = fork();
	if (pid == 0) {
		_exit(code);
	}
	if (write(out[1], ligne, strlen(ligne)) < 0) {}
	close(out[1]);
	pw_pid = pid;
	pw_len = 0;
	pw_note[0] = 0;
	/* comme la boucle d'événements : pw_ready est rappelé tant qu'il attend
	 * la suite (il ne conclut qu'à la fin du tube, et remet alors pw_pid à 0) */
	for (int i = 0; i < 16 && pw_pid; i++) {
		pw_ready(out[0], NULL);
	}
}

static bool present(const char *p) {
	struct stat st;
	return lstat(p, &st) == 0;
}

int main(void) {
	const char *home = getenv("HOME");
	char d[4096], mark[4200], in[4300];
	if (!home) {
		puts("KO  HOME requis");
		return 1;
	}
	snprintf(d, sizeof(d), "%s/.config", home);
	mkdir(d, 0700);
	snprintf(d, sizeof(d), "%s/.config/ztos", home);
	mkdir(d, 0700);
	snprintf(mark, sizeof(mark), "%s/mot-de-passe-a-changer", d);

	FILE *f = fopen(mark, "w");
	if (f) {
		fclose(f);
	}
	verdict(present(mark) && pw_initial(), "marqueur posé : pw_initial() vrai");
	reponse(1, "passwd: Authentication token manipulation error\n");
	verdict(present(mark), "ztos-passwd en échec : le marqueur reste");
	verdict(!strncmp(pw_note, "not changed", 11) || !strncmp(pw_note, "non modifié", 12),
		"ztos-passwd en échec : « non modifié »");
	reponse(0, "passwd: password updated successfully\n");
	verdict(!present(mark) && !pw_initial(), "ztos-passwd réussi : le marqueur est effacé");
	verdict(!strcmp(pw_note, ZT_("password changed")), "ztos-passwd réussi : « mot de passe modifié »");
	reponse(0, "passwd: password updated successfully\n");
	verdict(!strcmp(pw_note, ZT_("password changed")), "réussi sans marqueur : rien à effacer, pas d'erreur");
	/* un marqueur qu'unlink ne peut pas effacer : un dossier non vide */
	mkdir(mark, 0700);
	snprintf(in, sizeof(in), "%s/x", mark);
	f = fopen(in, "w");
	if (f) {
		fclose(f);
	}
	reponse(0, "passwd: password updated successfully\n");
	verdict(present(mark) && strstr(pw_note, "mot-de-passe-a-changer") != NULL,
		"marqueur impossible à effacer : la page le dit");
	unlink(in);
	rmdir(mark);
	printf("== %d OK, %d KO\n", ok, ko);
	return ko ? 1 : 0;
}
