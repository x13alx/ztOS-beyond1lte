/*
 * test-ztstore-lecture-seule : le Store sur un système en lecture seule
 * (correctif 0090 de ztMETRO, ztOS 0.5.2), et les deux échecs qui étaient muets.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 * Licence : GPL-2.0-or-later, comme store/ztstore.c qu'il inclut.
 *
 * Compilé par scripts/test-ztstore-lecture-seule.sh dans la racine arm64, à la
 * place de store/ztstore.c (qu'il inclut, son main renommé), avec le reste du
 * Store et le cœur. Lancé dans un espace de noms où :
 *   /tmp/zt/ro-db  une base de pacman d'essai, remontée en LECTURE SEULE
 *                  (local/foot : installé, avec son .desktop) ;
 *   /tmp/zt/rw-db  la même, inscriptible ;
 *   ARG/ro.conf, ARG/rw.conf : pacman.conf d'essai (DBPath sur l'une, l'autre) ;
 *   HOME, XDG_RUNTIME_DIR : des dossiers d'essai vides (ztmetro.ctl : un tube).
 * Lecture seule : sys_ro ; rien créé sous HOME (ni .cache, ni .config/ztstore),
 * ni demande dans XDG_RUNTIME_DIR ; la page « populaires » sans recherche, ni
 * liste, son onglet suivant « installées » ; les détails sans installer,
 * mettre à jour ni supprimer (« ouvrir » pour foot) ; les trois actions ne
 * lancent rien (inst au repos, rien à ztmetro.ctl) ; pas de recherche, pas de
 * requête des mises à jour de l'AUR.
 * Inscriptible (témoin) : pas sys_ro ; la recherche et « installer » sont là.
 * Puis, hors lecture seule : une installation qui n'a pas pu être demandée
 * (pas de XDG_RUNTIME_DIR) ouvre la page de progression (go : nav empilée),
 * inst en échec ; « ouvrir » qui échoue le dit (open_failed), qui réussit non.
 * Rendus : ARG/ro-top.png, ro-installed.png, ro-detail-foot.png, ro-detail-htop.png.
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

static int ctl_rd = -1;
static void lu(char *out, size_t size) {
	ssize_t n = ctl_rd >= 0 ? read(ctl_rd, out, size - 1) : -1;
	out[n > 0 ? n : 0] = 0;
}

static bool hit(int action) {
	for (int i = 0; i < zmc.n_hits; i++) {
		if (zmc.hits[i].action == action) {
			return true;
		}
	}
	return false;
}

static int pivot_arg(void) {
	for (int i = 0; i < zmc.n_hits; i++) {
		if (zmc.hits[i].action == ZMC_ACT_PIVOT) {
			return zmc.hits[i].arg;
		}
	}
	return -1;
}

static bool there(const char *a, const char *b) {
	char p[4400];
	struct stat st;
	snprintf(p, sizeof(p), "%s/%s", a, b);
	return lstat(p, &st) == 0;
}

static void charge(const char *conf) {
	setenv("ZTSTORE_PACMAN_CONF", conf, 1);
	struct load *l = calloc(1, sizeof(*l));
	load_local(l);
	apply_load(l);
	loading = false;
}

static void montre(const char *name) {
	struct pkg *p = ri ? repo_find_local(ri, name) : NULL;
	pkg_free(shown);
	if (p) {
		shown = pkg_copy(p);
	} else {
		shown = pkg_new(name, "extra");
		set_str(&shown->version, "1-1");
		set_str(&shown->desc, "paquet d'essai");
	}
}

int main(int argc, char **argv) {
	const char *dir = argc > 1 ? argv[1] : "/tmp";
	const char *home = getenv("HOME"), *run = getenv("XDG_RUNTIME_DIR");
	char conf[600], png[600], ctl[4200], got[512];
	if (!home || !run) {
		puts("KO  HOME et XDG_RUNTIME_DIR requis");
		return 1;
	}
	snprintf(ctl, sizeof(ctl), "%s/ztmetro.ctl", run);
	unlink(ctl);
	if (mkfifo(ctl, 0600) != 0 || (ctl_rd = open(ctl, O_RDONLY | O_NONBLOCK)) < 0) {
		puts("KO  ztmetro.ctl d'essai impossible");
		return 1;
	}

	/* ---- lecture seule ---- */
	snprintf(conf, sizeof(conf), "%s/ro.conf", dir);
	charge(conf);
	verdict(sys_ro, "lecture seule : base sur un système de fichiers en lecture seule, sys_ro");
	verdict(ri && repo_find_local(ri, "foot"), "lecture seule : la base est lue (foot installé)");
	verdict(!there(home, ".cache"), "lecture seule : rien créé sous HOME/.cache au chargement");
	verdict(!there(home, ".config/ztstore"), "lecture seule : pas de HOME/.config/ztstore au chargement");
	verdict(sections.n == 0, "lecture seule : aucune liste de « populaires »");

	zmc.page = P_TOP;
	snprintf(png, sizeof(png), "%s/ro-top.png", dir);
	zmc_render_png(&app, P_TOP, 2400, png);
	verdict(!hit(ACT_SEARCHBOX), "lecture seule, populaires : pas de champ de recherche");
	verdict(!hit(ACT_SEE_ALL) && !hit(ACT_PKG), "lecture seule, populaires : ni liste, ni paquet");
	verdict(pivot_arg() == P_INSTALLED, "lecture seule, populaires : l'onglet suivant est « installées »");

	snprintf(png, sizeof(png), "%s/ro-installed.png", dir);
	zmc_render_png(&app, P_INSTALLED, 2400, png);
	verdict(hit(ACT_PKG), "lecture seule, installées : les applis du téléphone sont listées");

	montre("foot");
	snprintf(png, sizeof(png), "%s/ro-detail-foot.png", dir);
	zmc_render_png(&app, P_DETAIL, 2400, png);
	verdict(hit(ACT_OPEN), "lecture seule, détails de foot : « ouvrir »");
	verdict(!hit(ACT_INSTALL) && !hit(ACT_REMOVE) && !hit(ACT_UPDATE),
		"lecture seule, détails de foot : ni installer, ni supprimer, ni mettre à jour");
	montre("htop");
	snprintf(png, sizeof(png), "%s/ro-detail-htop.png", dir);
	zmc_render_png(&app, P_DETAIL, 2400, png);
	verdict(!hit(ACT_INSTALL) && !hit(ACT_OPEN) && !hit(ACT_RECIPE),
		"lecture seule, détails de htop (absent) : aucun bouton");

	int acts[] = { ACT_INSTALL, ACT_UPDATE, ACT_REMOVE };
	const char *noms[] = { "installer", "mettre à jour", "supprimer" };
	for (int i = 0; i < 3; i++) {
		char what[200];
		inst.state = INST_IDLE;
		ro_refused = false;
		zmc.page = P_DETAIL;
		int nav_avant = n_nav;
		activate(acts[i], 0);
		snprintf(what, sizeof(what), "lecture seule : « %s » ne lance rien (inst au repos, page inchangée)", noms[i]);
		verdict(inst.state == INST_IDLE && n_nav == nav_avant && zmc.page == P_DETAIL, what);
		snprintf(what, sizeof(what), "lecture seule : « %s » refusé (ro_refused)", noms[i]);
		verdict(ro_refused, what);
		lu(got, sizeof(got));
		snprintf(what, sizeof(what), "lecture seule : « %s » : rien à ztmetro.ctl (%s)", noms[i], got[0] ? got : "rien");
		verdict(!got[0], what);
	}
	verdict(!there(run, "ztstore"), "lecture seule : aucune demande écrite dans XDG_RUNTIME_DIR");

	snprintf(query, sizeof(query), "foot");
	search_now();
	verdict(!searching && found_repo.n == 0 && found_aur.n == 0, "lecture seule : aucune recherche");
	query[0] = 0;
	check_aur_updates();
	verdict(!aur_updates_loading, "lecture seule : aucune requête des mises à jour de l'AUR");
	verdict(!there(home, ".cache") && !there(home, ".config/ztstore"),
		"lecture seule : à la fin, toujours rien du Store sous HOME");

	/* ---- inscriptible (témoin : le comportement d'avant) ---- */
	snprintf(conf, sizeof(conf), "%s/rw.conf", dir);
	charge(conf);
	verdict(!sys_ro, "inscriptible : pas sys_ro");
	zmc.page = P_TOP;
	snprintf(png, sizeof(png), "%s/rw-top.png", dir);
	zmc_render_png(&app, P_TOP, 2400, png);
	verdict(hit(ACT_SEARCHBOX), "inscriptible, populaires : le champ de recherche est là");
	verdict(pivot_arg() == P_CATS, "inscriptible, populaires : l'onglet suivant est « catégories »");
	montre("htop");
	snprintf(png, sizeof(png), "%s/rw-detail-htop.png", dir);
	zmc_render_png(&app, P_DETAIL, 2400, png);
	verdict(hit(ACT_INSTALL), "inscriptible, détails de htop : « installer »");

	/* une installation qui n'a pas pu être demandée : la page qui le dit */
	unsetenv("XDG_RUNTIME_DIR");
	inst.state = INST_IDLE;
	zmc.page = P_DETAIL;
	int nav_avant = n_nav;
	activate(ACT_INSTALL, 0);
	verdict(inst.state == INST_FAILED, "demande impossible : inst en échec");
	verdict(n_nav == nav_avant + 1 && nav[n_nav - 1] == P_DETAIL,
		"demande impossible : la page de progression s'ouvre (go depuis les détails)");
	verdict(inst.error[0] != 0, "demande impossible : la raison est écrite (inst.error)");
	setenv("XDG_RUNTIME_DIR", run, 1);
	inst_clear();

	/* « ouvrir » */
	zmc.page = P_DETAIL;
	montre("htop");
	set_str(&shown->desktop, "/nonexistent/zt-essai.desktop");
	activate(ACT_OPEN, 0);
	verdict(open_failed, "ouvrir : .desktop illisible : open_failed");
	snprintf(png, sizeof(png), "%s/essai.desktop", dir);
	FILE *f = fopen(png, "w");
	if (f) {
		fputs("[Desktop Entry]\nName=essai\nExec=/usr/bin/true %U\n", f);
		fclose(f);
	}
	set_str(&shown->desktop, png);
	activate(ACT_OPEN, 0);
	lu(got, sizeof(got));
	verdict(!open_failed && !strcmp(got, "launch /usr/bin/true\n"), "ouvrir : lancé par ztmetro.ctl, pas de note");

	close(ctl_rd);
	unlink(ctl);
	printf("== %d OK, %d KO\n", ok, ko);
	return ko ? 1 : 0;
}
