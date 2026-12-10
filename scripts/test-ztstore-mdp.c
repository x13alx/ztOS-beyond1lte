/*
 * test-ztstore-mdp : le Store tant que le mot de passe est celui de
 * l'installation (correctif 0011 de ztMETRO, ztOS 0.4).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-11-24.
 * Licence : GPL-2.0-or-later, comme store/ztstore.c qu'il inclut.
 *
 * Compilé par scripts/test-ztmetro-patches.sh dans la racine arm64, à la place
 * de store/ztstore.c (qu'il inclut, son main renommé), avec le reste du Store
 * et le cœur. HOME et XDG_RUNTIME_DIR : des dossiers d'essai vides.
 *   - sans le marqueur ~/.config/ztos/mot-de-passe-a-changer : rien n'est
 *     refusé, Paramètres n'est pas ouvert ;
 *   - avec : « installer », « mettre à jour » et « supprimer » ne lancent rien
 *     (aucun systemctl : inst reste au repos, la page reste celle des
 *     détails), la note est due, et ztmetro.ctl reçoit exactement
 *     « launch /usr/local/bin/ztsettings password » ;
 *   - un marqueur en lien (même cassé) compte aussi ; sans lui, plus de note.
 * Le rendu de la page des détails avec la note : ARG/store-mdp.png.
 * Sortie : « OK … » ou « KO … », code 0 seulement si tout est OK.
 */
#define main ztstore_main
#include "../ztstore.c"
#undef main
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

/* ce que ztmetro.ctl a reçu depuis la dernière lecture */
static int ctl_rd = -1;
static void lu(char *out, size_t size) {
	ssize_t n = ctl_rd >= 0 ? read(ctl_rd, out, size - 1) : -1;
	out[n > 0 ? n : 0] = 0;
}

static void demande(int action, const char *nom) {
	char what[300], got[256];
	inst.state = INST_IDLE;
	zmc.page = P_DETAIL;
	pw_refused = false;
	activate(action, 0);
	snprintf(what, sizeof(what), "marqueur : « %s » ne lance rien (inst au repos)", nom);
	verdict(inst.state == INST_IDLE, what);
	snprintf(what, sizeof(what), "marqueur : « %s » : la page reste celle des détails", nom);
	verdict(zmc.page == P_DETAIL, what);
	snprintf(what, sizeof(what), "marqueur : « %s » : la note « Changez d'abord… » est due", nom);
	verdict(pw_refused && pw_initial(), what);
	lu(got, sizeof(got));
	snprintf(what, sizeof(what), "marqueur : « %s » : ztmetro.ctl reçoit « launch /usr/local/bin/ztsettings password » (%s)",
		nom, got[0] ? "reçu" : "rien");
	verdict(!strcmp(got, "launch /usr/local/bin/ztsettings password\n"), what);
}

int main(int argc, char **argv) {
	const char *dir = argc > 1 ? argv[1] : "/tmp";
	const char *home = getenv("HOME"), *run = getenv("XDG_RUNTIME_DIR");
	char d[4096], mark[4200], ctl[4200], png[600], got[256];
	if (!home || !run) {
		puts("KO  HOME et XDG_RUNTIME_DIR requis");
		return 1;
	}
	snprintf(d, sizeof(d), "%s/.config", home);
	mkdir(d, 0700);
	snprintf(d, sizeof(d), "%s/.config/ztos", home);
	mkdir(d, 0700);
	snprintf(mark, sizeof(mark), "%s/mot-de-passe-a-changer", d);
	unlink(mark);
	snprintf(ctl, sizeof(ctl), "%s/ztmetro.ctl", run);
	unlink(ctl);
	if (mkfifo(ctl, 0600) != 0 || (ctl_rd = open(ctl, O_RDONLY | O_NONBLOCK)) < 0) {
		puts("KO  ztmetro.ctl d'essai impossible");
		return 1;
	}
	loading = false;
	shown = pkg_new("firefox", "extra");
	set_str(&shown->version, "160.0.1-1");
	set_str(&shown->desc, "paquet d'essai");

	/* sans le marqueur */
	verdict(!pw_initial(), "sans marqueur : pw_initial() faux");
	verdict(!pw_must_change(), "sans marqueur : rien n'est refusé");
	lu(got, sizeof(got));
	verdict(!got[0], "sans marqueur : Paramètres n'est pas ouvert");

	/* avec le marqueur */
	int fd = open(mark, O_WRONLY | O_CREAT | O_EXCL, 0644);
	verdict(fd >= 0, "marqueur posé");
	if (fd >= 0) {
		close(fd);
	}
	demande(ACT_INSTALL, "installer");
	zmc.page = P_DETAIL;
	snprintf(png, sizeof(png), "%s/store-mdp.png", dir);
	zmc_render_png(&app, P_DETAIL, 1200, png);
	demande(ACT_UPDATE, "mettre à jour");
	demande(ACT_REMOVE, "supprimer");

	/* un lien compte aussi (même cassé) */
	unlink(mark);
	verdict(symlink("/nonexistent/x", mark) == 0 && pw_initial(), "marqueur en lien cassé : compte aussi");

	/* plus de marqueur : plus de note, plus rien de refusé */
	unlink(mark);
	verdict(!pw_initial() && !(pw_refused && pw_initial()), "marqueur effacé : plus de note");
	verdict(!pw_must_change(), "marqueur effacé : rien n'est refusé");
	lu(got, sizeof(got));
	verdict(!got[0], "marqueur effacé : Paramètres n'est plus ouvert");

	close(ctl_rd);
	unlink(ctl);
	printf("== %d OK, %d KO\n", ok, ko);
	return ko ? 1 : 0;
}
