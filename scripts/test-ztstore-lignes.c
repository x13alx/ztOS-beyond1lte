/*
 * test-ztstore-lignes : le défaut « un appui ouvre le mauvais paquet » du
 * Store (ztOS 0.3), et sa correction par le correctif 0009 de ztMETRO.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-11-24.
 * Licence : GPL-2.0-or-later, comme store/ztstore.c qu'il inclut.
 *
 * Compilé par scripts/test-ztmetro-patches.sh dans la racine arm64, à la place
 * de store/ztstore.c (qu'il inclut, son main renommé), avec le reste du Store
 * et le cœur. La séquence du téléphone, par le vrai code du cœur :
 *   1. la page de recherche est dessinée (page_snapshot) : ses cibles, dont
 *      « firefox » en ligne 0 ;
 *   2. l'accueil est dessiné par pivot_snapshot, la fonction qu'appelle
 *      back_prepare() quand la recherche est au repos (zmc_render_png avec
 *      ZMC_RENDER_SCROLL) : le cœur remet les cibles de la recherche, mais le
 *      Store a dessiné l'accueil, dont le paquet du bandeau, en ligne 0 ;
 *   3. un appui sur la première ligne de la recherche (ACT_PKG et son arg,
 *      lus dans les cibles du cœur) ; la page ouverte doit être firefox.
 * Sans 0009 : « aur-sync-vote » s'ouvre (le défaut vu par x13alx) ; avec : firefox.
 * Sortie : « OK … » ou « KO … », code 0 seulement si tout est OK.
 */
#define main ztstore_main
#include "../ztstore.c"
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

static struct pkg *paquet(const char *name) {
	struct pkg *p = pkg_new(name, "extra");	/* (dépôt : pas de travail de l'AUR) */
	set_str(&p->version, "1-1");
	set_str(&p->desc, "paquet d'essai");
	return p;
}

/* l'arg de la première cible ACT_PKG du cœur : ce qu'un appui enverrait */
static int premiere_ligne(void) {
	for (int i = 0; i < zmc.n_hits; i++) {
		if (zmc.hits[i].action == ACT_PKG) {
			return zmc.hits[i].arg;
		}
	}
	return -1;
}

int main(int argc, char **argv) {
	const char *dir = argc > 1 ? argv[1] : "/tmp";
	char png[512];
	loading = false;
	/* l'accueil : une liste, son premier paquet au bandeau */
	struct section *s = calloc(1, sizeof(*s));
	s->title = strdup("popular apps");
	s->source = strdup("repo");
	s->sort = strdup("popular");
	s->caption = strdup("essai");
	s->count = 3;
	vec_push(&s->items, paquet("aur-sync-vote"));
	vec_push(&s->items, paquet("gimp"));
	vec_push(&sections, s);
	/* la recherche : « firefox » en premier */
	snprintf(query, sizeof(query), "firefox");
	vec_push(&found_repo, paquet("firefox"));
	vec_push(&found_repo, paquet("firefox-i18n-fr"));

	snprintf(png, sizeof(png), "%s/lignes-recherche.png", dir);
	zmc_render_png(&app, P_SEARCH, 1200, png);
	int arg = premiere_ligne();
	verdict(arg == 0, "recherche dessinée : firefox est la ligne 0 de ses cibles");

	setenv("ZMC_RENDER_SCROLL", "0", 1);	/* l'accueil par pivot_snapshot, comme back_prepare */
	snprintf(png, sizeof(png), "%s/lignes-accueil.png", dir);
	zmc_render_png(&app, P_TOP, 1200, png);
	unsetenv("ZMC_RENDER_SCROLL");
	verdict(premiere_ligne() == arg, "accueil dessiné d'avance : le cœur a remis les cibles de la recherche");

	zmc.page = P_SEARCH;
	zmc.anim_active = true;	/* zmc_go ne lance pas d'animation (pas d'écran ici) */
	activate(ACT_PKG, arg);
	const char *ouvert = shown && shown->name ? shown->name : "(rien)";
	char what[200];
	snprintf(what, sizeof(what), "appui sur la ligne 0 de la recherche : %s ouvert (attendu : firefox)", ouvert);
	verdict(!strcmp(ouvert, "firefox"), what);

	/* l'accueil lui-même, au premier plan : son bandeau ouvre aur-sync-vote */
	zmc.page = P_TOP;
	snprintf(png, sizeof(png), "%s/lignes-accueil2.png", dir);
	zmc_render_png(&app, P_TOP, 1200, png);
	activate(ACT_PKG, premiere_ligne());
	ouvert = shown && shown->name ? shown->name : "(rien)";
	snprintf(what, sizeof(what), "appui sur le bandeau de l'accueil : %s ouvert (attendu : aur-sync-vote)", ouvert);
	verdict(!strcmp(ouvert, "aur-sync-vote"), what);

	printf("== %d OK, %d KO\n", ok, ko);
	return ko ? 1 : 0;
}
