// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur/essais/wpe : la couche vueweb-wpe.c contre le vrai
 * WPE WebKit 2.54, sans écran ni cœur (écran sans tête de WPE ; les deux
 * rappels de boucle du cœur sont des bouchons, la boucle est menée par
 * vueweb_attendre). Pages locales (file://), rien ne sort sur le réseau.
 * Construit et lancé par scripts/navigateur-wpe-arm64.sh dans la racine arm64.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <dirent.h>
#include <poll.h>

#include <glib.h>

#include "vueweb.h"
#include "zc-util.h"
#include "zrnmetrocore.h"

/* ---- bouchons : ce que vueweb-wpe.c prend du cœur et de commun/ ----
 * La boucle du cœur est refaite ici telle qu'elle sert l'appli : les
 * descripteurs donnés par zmc_watch_fd (lecture), une seule minuterie
 * (zmc_every), rien d'autre. Si la couche oublie de demander un réveil,
 * l'essai le voit : rien n'avance. */
struct zmc_state zmc;
#define SURV_MAX 64
static struct { int fd; void (*pret)(int, void *); void *d; } surv[SURV_MAX];
static int n_surv, minuterie_ms;
static void (*minuterie)(void);
static int presentes, dmabufs_offerts, dessins_gpu;
static bool faux_gpu;	/* l'import « réussit » : la voie GPU, sans GPU */
void zmc_watch_fd(int fd, void (*ready)(int fd, void *data), void *data)
{
	for (int i = 0; i < n_surv; i++)
		if (surv[i].fd == fd) {
			surv[i] = surv[--n_surv];
			break;
		}
	if (ready && n_surv < SURV_MAX) {
		surv[n_surv].fd = fd;
		surv[n_surv].pret = ready;
		surv[n_surv++].d = data;
	}
}
/* comme le cœur : la minuterie revient toutes les `ms`, à son échéance */
static gint64 echeance;
void zmc_every(int ms, void (*tick)(void))
{
	minuterie_ms = tick ? ms : 0;
	minuterie = tick;
	echeance = g_get_monotonic_time() + (gint64)minuterie_ms * 1000;
}
void zmc_present(void) { presentes++; }
void *zmc_gpu_dmabuf_import(int w, int h, uint32_t fourcc, uint64_t modifier, int planes,
			    const int *fds, const uint32_t *offsets, const uint32_t *strides)
{
	(void)w; (void)h; (void)fourcc; (void)modifier; (void)planes; (void)fds; (void)offsets; (void)strides;
	dmabufs_offerts++;
	return faux_gpu ? malloc(1) : NULL;
}
void zmc_gpu_dmabuf_free(void *image) { free(image); }
void zmc_gpu_dmabuf(void *image, const double corners[4][3], double alpha) { (void)image; (void)corners; (void)alpha; dessins_gpu++; }

/* un tour de la boucle du cœur : attend un descripteur ou la minuterie
 * (`plafond` ms au plus), puis sert ce qui est prêt */
static void tour(int plafond)
{
	struct pollfd p[SURV_MAX];
	int n = n_surv, att = plafond;
	if (minuterie) {
		gint64 reste = (echeance - g_get_monotonic_time()) / 1000;
		att = reste < 0 ? 0 : reste < plafond ? (int)reste : plafond;
	}
	for (int i = 0; i < n; i++)
		p[i] = (struct pollfd){ .fd = surv[i].fd, .events = POLLIN };
	int r = poll(p, (nfds_t)n, att);
	for (int i = 0; r > 0 && i < n; i++)
		if (p[i].revents)
			for (int j = 0; j < n_surv; j++)
				if (surv[j].fd == p[i].fd) {
					surv[j].pret(surv[j].fd, surv[j].d);
					break;
				}
	if (minuterie && g_get_monotonic_time() >= echeance) {
		void (*t)(void) = minuterie;
		echeance += (gint64)minuterie_ms * 1000;	/* (zmc_every dans t() la repose) */
		t();
	}
}

/* la boucle « comme le cœur » pendant `ms` ; si la page a une image GPU,
 * l'appli la dessinerait depuis .overlay à chaque présentation */
static struct vueweb *vue_montree;
static void boucle(int ms)
{
	gint64 fin = g_get_monotonic_time() + (gint64)ms * 1000;
	while (g_get_monotonic_time() < fin) {
		int p = presentes;
		tour(16);
		if (presentes != p && vue_montree)
			vueweb_presenter(vue_montree);
	}
}
static bool chemin(char *s, size_t n, const char *base, const char *appli, const char *nom)
{
	int r = snprintf(s, n, "%s/%s/%s", base, appli, nom ? nom : "");
	char d[1024];
	snprintf(d, sizeof(d), "%s/%s", base, appli);
	mkdir(base, 0700);
	mkdir(d, 0700);
	return r > 0 && (size_t)r < n;
}
bool zc_chemin_donnees(char *s, size_t n, const char *appli, const char *nom) { return chemin(s, n, getenv("ESSAI_DONNEES"), appli, nom); }
bool zc_chemin_cache(char *s, size_t n, const char *appli, const char *nom) { return chemin(s, n, getenv("ESSAI_CACHE"), appli, nom); }

/* ---- l'essai ---- */
static int ok, ko, finis, echecs, images;
extern int vueweb_images_gpu, vueweb_images_copiees;

static void verifie(int vrai, const char *quoi)
{
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	fflush(stdout);
	vrai ? ok++ : ko++;
}

static int externes, telech_finis, telech_echecs;
static char dernier_externe[256], telech_chemin[1024];
static uint64_t telech_recu;

static void r_change(struct vueweb *v, void *d) { (void)v; (void)d; }
static void r_image(struct vueweb *v, void *d) { (void)v; (void)d; images++; }
static void r_fini(struct vueweb *v, bool reussi, void *d) { (void)v; (void)d; reussi ? finis++ : echecs++; }
static void r_externe(struct vueweb *v, const char *a, void *d)
{
	(void)v;
	(void)d;
	externes++;
	snprintf(dernier_externe, sizeof(dernier_externe), "%s", a);
}
/* le clavier : ce que la couche dit à l'appli, et quand */
static int saisies, saisie_genre;
static bool saisie_actif;
static double saisie_bas;
static gint64 saisie_quand;
static void r_saisie(struct vueweb *v, bool actif, double bas, int genre, void *d)
{
	(void)v;
	(void)d;
	saisies++;
	saisie_actif = actif;
	saisie_bas = bas;
	saisie_genre = genre;
	saisie_quand = g_get_monotonic_time();
}
static const struct vueweb_rappels rappels = {
	.change = r_change, .image = r_image, .fini = r_fini, .externe = r_externe, .saisie = r_saisie,
};

static void suivi(const struct vueweb_telech *t)
{
	if (t->etat == VW_TELECH_EN_COURS)
		return;
	snprintf(telech_chemin, sizeof(telech_chemin), "%s", t->chemin);
	telech_recu = t->recu;
	t->etat == VW_TELECH_FINI ? telech_finis++ : telech_echecs++;
}

/* les processus du moteur (WPEWebProcess, WPENetworkProcess) et leur mémoire */
static void processus(int *web, int *reseau, long *ko)
{
	*web = *reseau = 0;
	*ko = 0;
	DIR *proc = opendir("/proc");
	struct dirent *ent;
	while (proc && (ent = readdir(proc))) {
		int pid = atoi(ent->d_name);
		if (pid <= 0)
			continue;
		char c[64], ligne[512];
		/* la ligne de commande, pas comm : sous qemu, comm peut être celui de qemu */
		snprintf(c, sizeof(c), "/proc/%d/cmdline", pid);
		FILE *f = fopen(c, "r");
		if (!f)
			continue;
		size_t lu = fread(ligne, 1, sizeof(ligne) - 1, f);
		fclose(f);
		for (size_t i = 0; i < lu; i++)
			if (!ligne[i])
				ligne[i] = ' ';
		ligne[lu] = 0;
		bool w = strstr(ligne, "WPEWebProcess") != NULL, r = strstr(ligne, "WPENetworkProcess") != NULL;
		if (!w && !r)
			continue;
		*web += w;
		*reseau += r;
		snprintf(c, sizeof(c), "/proc/%d/status", pid);
		if ((f = fopen(c, "r"))) {
			while (fgets(ligne, sizeof(ligne), f))
				if (!strncmp(ligne, "VmRSS:", 6))
					*ko += atol(ligne + 6);
			fclose(f);
		}
	}
	if (proc)
		closedir(proc);
}

static long rss_moi(void)
{
	char ligne[256];
	long ko = 0;
	FILE *f = fopen("/proc/self/status", "r");
	while (f && fgets(ligne, sizeof(ligne), f))
		if (!strncmp(ligne, "VmRSS:", 6))
			ko = atol(ligne + 6);
	if (f)
		fclose(f);
	return ko;
}

static long taille_fichier(const char *c)
{
	struct stat st;
	return stat(c, &st) == 0 ? (long)st.st_size : -1;
}

/* attend que `*compteur` dépasse `avant`, 90 s au plus (qemu est lent) */
static bool attendre(int *compteur, int avant)
{
	for (int i = 0; i < 900 && *compteur <= avant; i++)
		boucle(100);
	return *compteur > avant;
}

/* le titre arrive après « chargement fini » : on l'attend, 30 s au plus */
static bool titre(struct vueweb *v, const char *attendu)
{
	for (int i = 0; i < 300 && strcmp(vueweb_titre(v), attendu); i++)
		boucle(100);
	return !strcmp(vueweb_titre(v), attendu);
}

static void page(const char *chemin_, const char *titre, const char *fond, const char *texte)
{
	FILE *f = fopen(chemin_, "w");
	if (!f)
		return;
	fprintf(f, "<!doctype html><meta charset=utf-8><title>%s</title>"
		   "<body style=\"margin:0;background:%s;height:2000px\"><p>%s</p></body>", titre, fond, texte);
	fclose(f);
}

/* la couleur au milieu de l'image de la vue (vignette de 40 × 40) */
static unsigned milieu(struct vueweb *v)
{
	cairo_surface_t *s = vueweb_vignette(v, 40, 40);
	if (!s)
		return 0xffffffffu;
	cairo_surface_flush(s);
	unsigned c = ((unsigned *)cairo_image_surface_get_data(s))[20 * cairo_image_surface_get_stride(s) / 4 + 20] & 0xffffff;
	cairo_surface_destroy(s);
	return c;
}

static int proche(unsigned c, unsigned r, unsigned g, unsigned b)
{
	int dr = (int)((c >> 16) & 255) - (int)r, dg = (int)((c >> 8) & 255) - (int)g, db = (int)(c & 255) - (int)b;
	return dr * dr + dg * dg + db * db < 30 * 30;
}

/* l'image suit la page : la première arrivée peut montrer l'état d'avant
 * (WebKit rend encore) ; on attend la couleur, 30 s au plus (qemu) */
static unsigned couleur(struct vueweb *v, unsigned r, unsigned g, unsigned b)
{
	unsigned c = milieu(v);
	for (int i = 0; i < 300 && !proche(c, r, g, b); i++) {
		boucle(100);
		c = milieu(v);
	}
	return c;
}

int main(void)
{
	char un[512], deux[512], quoi[256];
	const char *d = getenv("ESSAI_PAGES");
	if (!d)
		d = "/tmp";
	snprintf(un, sizeof(un), "%s/un.html", d);
	snprintf(deux, sizeof(deux), "%s/deux.html", d);
	page(un, "Un", "#e51400", "Bonjour, bonjour.");
	page(deux, "Deux", "#60a917", "Deuxième page.");
	char u_un[600], u_deux[600];
	snprintf(u_un, sizeof(u_un), "file://%s", un);
	snprintf(u_deux, sizeof(u_deux), "file://%s", deux);

	zmc.scale = 2;
	struct vueweb *v = vueweb_creer(false, &rappels, NULL);
	verifie(v != NULL, "une vue sur l'écran sans tête de WPE");
	if (!v)
		goto fin;
	vueweb_placer(v, 0, 0, 360, 640);
	vueweb_charger(v, u_un);
	verifie(attendre(&finis, 0), "première page chargée (load-changed : fini)");
	verifie(titre(v, "Un"), "titre lu (il arrive après « chargement fini »)");
	verifie(!strcmp(vueweb_adresse(v), u_un), "adresse lue");
	verifie(vueweb_surete(v) == VW_SANS_CHIFFRE, "file:// : pas de cadenas");
	vue_montree = v;
	verifie(attendre(&images, 0), "une image de la page reçue (tampon remis par WebKit à notre vue, copié au banc)");
	unsigned c = couleur(v, 0xe5, 0x14, 0x00);
	snprintf(quoi, sizeof(quoi), "l'image est rouge au milieu (#%06x)", c);
	verifie(proche(c, 0xe5, 0x14, 0x00), quoi);

	int f = finis;
	vueweb_charger(v, u_deux);
	verifie(attendre(&finis, f) && titre(v, "Deux"), "seconde page chargée");
	int im = images;
	attendre(&images, im);
	c = couleur(v, 0x60, 0xa9, 0x17);
	snprintf(quoi, sizeof(quoi), "l'image suit : verte (#%06x)", c);
	verifie(proche(c, 0x60, 0xa9, 0x17), quoi);
	verifie(vueweb_peut_reculer(v) && !vueweb_peut_avancer(v), "historique : on peut reculer, pas avancer");
	f = finis;
	vueweb_precedent(v);
	verifie(attendre(&finis, f) && titre(v, "Un"), "précédent : la première page");
	verifie(vueweb_peut_avancer(v), "on peut avancer de nouveau");

	/* l'état de session : un onglet déchargé puis rouvert */
	void *etat = NULL;
	size_t n = 0;
	verifie(vueweb_etat(v, &etat, &n) && n > 0, "état de session sérialisé");
	struct vueweb *v2 = vueweb_creer(false, &rappels, NULL);
	vueweb_placer(v2, 0, 0, 360, 640);
	f = finis;
	verifie(v2 && vueweb_restaurer(v2, etat, n), "état de session restauré dans une autre vue");
	verifie(attendre(&finis, f) && !strcmp(vueweb_adresse(v2), u_un), "la vue restaurée est sur la même page");
	verifie(vueweb_peut_avancer(v2), "et garde son historique (on peut avancer)");
	verifie(!vueweb_restaurer(v2, "abime", 5), "un état abîmé est refusé");
	free(etat);
	vueweb_detruire(v2);

	/* le doigt et le clavier : rien ne casse, la page reste */
	vueweb_toucher(v, 0, 7, 100, 300, 1000);
	vueweb_toucher(v, 1, 7, 100, 150, 1016);
	vueweb_toucher(v, 2, 7, 0, 0, 1032);
	vueweb_taper(v, "a");
	vueweb_taper(v, "\b");
	boucle(500);
	verifie(titre(v, "Un"), "doigt et touches transmis sans casser la vue");

	/* rechercher dans la page */
	vueweb_chercher(v, "bonjour", false);
	boucle(3000);
	int t = vueweb_chercher(v, "bonjour", false);
	snprintf(quoi, sizeof(quoi), "rechercher « bonjour » : %d trouvés (2 attendus)", t);
	verifie(t == 2, quoi);
	vueweb_chercher_fin(v);

	/* une vue privée */
	struct vueweb *p = vueweb_creer(true, &rappels, NULL);
	vueweb_placer(p, 0, 0, 360, 640);
	f = finis;
	vueweb_charger(p, u_deux);
	verifie(p && attendre(&finis, f) && titre(p, "Deux"), "vue privée : la page se charge");
	vueweb_detruire(p);

	/* ---- avec le serveur local (ESSAI_PORT) ---- */
	const char *ps = getenv("ESSAI_PORT");
	int port = ps ? atoi(ps) : 0;
	if (port > 0) {
		char u[128];
		vueweb_suivre_telechargements(suivi);

		/* un lien tel: touché : à l'appli ; une page qui s'y envoie seule : rien */
		snprintf(u, sizeof(u), "http://127.0.0.1:%d/lien.html", port);
		f = finis;
		vueweb_charger(v, u);
		verifie(attendre(&finis, f) && titre(v, "Lien"), "page à lien tel: chargée");
		im = images;
		attendre(&images, im);
		int e = externes;
		vueweb_toucher(v, 0, 3, 180, 200, 5000);
		vueweb_toucher(v, 2, 3, 0, 0, 5080);
		for (int i = 0; i < 100 && externes == e; i++)
			boucle(100);
		snprintf(quoi, sizeof(quoi), "lien tel: touché : donné à l'appli (%s)", dernier_externe);
		verifie(externes == e + 1 && !strcmp(dernier_externe, "tel:+33600000000"), quoi);
		verifie(titre(v, "Lien"), "et la page n'a pas changé");
		e = externes;
		snprintf(u, sizeof(u), "http://127.0.0.1:%d/auto.html", port);
		f = finis;
		vueweb_charger(v, u);
		attendre(&finis, f);
		boucle(3000);
		verifie(externes == e, "une page qui s'envoie seule vers tel: (sans geste) : rien n'est lancé");

		/* téléchargement complet, puis coupé net par le serveur */
		snprintf(u, sizeof(u), "http://127.0.0.1:%d/fichier.bin", port);
		vueweb_charger(v, u);
		attendre(&telech_finis, 0);
		snprintf(quoi, sizeof(quoi), "téléchargement fini : %s, %ld octets (200 000 attendus)", telech_chemin, taille_fichier(telech_chemin));
		verifie(telech_finis == 1 && taille_fichier(telech_chemin) == 200000 && strstr(telech_chemin, "/Downloads/fichier.bin"), quoi);
		vueweb_charger(v, u);
		attendre(&telech_finis, 1);
		verifie(strstr(telech_chemin, "/Downloads/fichier (1).bin") != NULL, "le même fichier une seconde fois : « fichier (1).bin », rien d'écrasé");
		snprintf(u, sizeof(u), "http://127.0.0.1:%d/coupe.bin", port);
		vueweb_charger(v, u);
		attendre(&telech_echecs, 0);
		long reste = taille_fichier(telech_chemin);
		snprintf(quoi, sizeof(quoi), "téléchargement coupé par le serveur : échec signalé (%llu octets reçus sur 5 000 000 ; fichier laissé : %ld)",
			 (unsigned long long)telech_recu, reste);
		verifie(telech_echecs == 1 && reste != 5000000, quoi);

		/* certificat refusé : la page n'est pas montrée */
		snprintf(u, sizeof(u), "https://127.0.0.1:%d/secret.html", port + 1);
		int ech = echecs;
		vueweb_charger(v, u);
		attendre(&echecs, ech);
		verifie(echecs > ech, "https, certificat signé par lui-même : chargement refusé");
		verifie(vueweb_surete(v) == VW_CERTIFICAT_REFUSE, "la barre le saura : certificat refusé");
		verifie(strcmp(vueweb_titre(v), "Secret") != 0, "la page au certificat refusé n'est pas montrée");
		verifie(vueweb_erreur(v) == VW_ERREUR_CERTIFICAT, "l'appli montrera sa page d'erreur (certificat)");
		echecs = ech;	/* (attendu : ne compte pas dans le bilan final) */

		/* page lourde : le temps jusqu'à la fin du chargement et à l'image */
		snprintf(u, sizeof(u), "http://127.0.0.1:%d/lourde.html", port);
		gint64 t0 = g_get_monotonic_time();
		f = finis;
		im = images;
		vueweb_charger(v, u);
		bool charge = attendre(&finis, f);
		gint64 t1 = g_get_monotonic_time();
		attendre(&images, im);
		gint64 t2 = g_get_monotonic_time();
		snprintf(quoi, sizeof(quoi), "page lourde (3 000 lignes, 400 blocs) : chargée en %.1f s, image en %.1f s (qemu, sans JIT)",
			 (t1 - t0) / 1e6, (t2 - t0) / 1e6);
		verifie(charge && titre(v, "Lourde"), quoi);
		for (int i = 0; i < 10; i++) {
			vueweb_toucher(v, 0, 4, 180, 500, 6000 + i * 100);
			vueweb_toucher(v, 1, 4, 180, 100, 6040 + i * 100);
			vueweb_toucher(v, 2, 4, 0, 0, 6080 + i * 100);
		}
		boucle(2000);
		verifie(titre(v, "Lourde"), "dix glissements sur la page lourde : la vue tient");

		/* point 3 : les images pendant un défilement (un glissement de 2 s,
		 * un mouvement toutes les 16 ms comme le panneau) */
		{
			int g0 = vueweb_images_gpu, c0 = vueweb_images_copiees;
			gint64 d0 = g_get_monotonic_time();
			vueweb_toucher(v, 0, 6, 180, 600, 9000);
			for (int i = 1; i <= 120; i++) {
				vueweb_toucher(v, 1, 6, 180, 600 - i * 4, 9000 + i * 16);
				boucle(16);
			}
			vueweb_toucher(v, 2, 6, 0, 0, 9000 + 121 * 16);
			double s = (g_get_monotonic_time() - d0) / 1e6;
			int n_im = vueweb_images_gpu - g0 + vueweb_images_copiees - c0;
			snprintf(quoi, sizeof(quoi), "défilement de %.1f s : %d images de WebKit (%.0f par seconde au banc : qemu, rendu logiciel ; "
				 "tampons DMA-BUF offerts : %d)", s, n_im, n_im / s, dmabufs_offerts);
			verifie(n_im > 0, quoi);
			/* la voie GPU, l'import « réussi » : les tampons doivent revenir
			 * à WebKit, sinon il cesse de rendre au bout de quelques images */
			if (dmabufs_offerts > 0) {
				faux_gpu = true;
				g0 = vueweb_images_gpu;
				int d_0 = dessins_gpu;
				for (int i = 1; i <= 120; i++) {
					vueweb_toucher(v, i == 1 ? 0 : 1, 8, 180, 100 + i * 4, 12000 + i * 16);
					boucle(16);
				}
				vueweb_toucher(v, 2, 8, 0, 0, 12000 + 121 * 16);
				boucle(1000);
				int milieu_n = vueweb_images_gpu;
				for (int i = 1; i <= 60; i++) {
					vueweb_toucher(v, i == 1 ? 0 : 1, 9, 180, 600 - i * 6, 15000 + i * 16);
					boucle(16);
				}
				vueweb_toucher(v, 2, 9, 0, 0, 15000 + 61 * 16);
				boucle(1000);
				snprintf(quoi, sizeof(quoi), "voie GPU : %d images importées, %d dessins, et WebKit rend encore après (tampons rendus)",
					 vueweb_images_gpu - g0, dessins_gpu - d_0);
				verifie(vueweb_images_gpu > milieu_n && dessins_gpu > d_0, quoi);
				faux_gpu = false;
			} else {
				printf("note : pas de tampon DMA-BUF au banc (écran sans tête, rendu logiciel) : la voie GPU s'essaie sur le téléphone\n");
			}
		}

		/* points 1 et 2 : les champs d'une page, le clavier, et le toucher
		 * qui va au bon champ du premier coup */
		snprintf(u, sizeof(u), "http://127.0.0.1:%d/champs.html", port);
		f = finis;
		vueweb_charger(v, u);
		verifie(attendre(&finis, f) && titre(v, "Champs"), "page à quatre champs chargée");
		im = images;
		attendre(&images, im);
		boucle(500);
		static const struct { const char *nom; double y; int genre; const char *tape, *attendu; } champs[] = {
			{ "nom", 70, VW_SAISIE_TEXTE, "abc", "nom=abc" },
			{ "mdp", 190, VW_SAISIE_TEXTE, "x7", "mdp=x7" },
			{ "tel", 310, VW_SAISIE_TELEPHONE, "06", "tel=06" },
			{ "num", 430, VW_SAISIE_CHIFFRES, "42", "num=42" },
		};
		for (size_t k = 0; k < sizeof(champs) / sizeof(champs[0]); k++) {
			int s = saisies;
			gint64 t0 = g_get_monotonic_time();
			vueweb_toucher(v, 0, 20 + (int)k, 180, champs[k].y, 20000 + (uint32_t)k * 1000);
			vueweb_toucher(v, 2, 20 + (int)k, 0, 0, 20000 + (uint32_t)k * 1000 + 70);
			for (int i = 0; i < 3000 && !(saisies > s && saisie_actif); i++)
				boucle(10);
			long long ms = saisies > s ? (long long)(saisie_quand - t0) / 1000 : -1LL;
			/* le genre et la position du curseur suivent le focus de peu */
			for (int i = 0; i < 300 && (saisie_genre != champs[k].genre || saisie_bas <= champs[k].y - 30 ||
						    saisie_bas > champs[k].y + 32); i++)
				boucle(10);
			snprintf(quoi, sizeof(quoi), "toucher le champ « %s » : clavier demandé en %lld ms (qemu), genre %d (%d attendu), bas du curseur %.0f",
				 champs[k].nom, ms, saisie_genre, champs[k].genre, saisie_bas);
			verifie(saisies > s && saisie_actif && saisie_genre == champs[k].genre, quoi);
			double bas = -1;
			bool actif = vueweb_saisie_active(v, &bas);
			snprintf(quoi, sizeof(quoi), "le bas du curseur est dans le champ « %s » (%.0f, champ de %.0f à %.0f)",
				 champs[k].nom, bas, champs[k].y - 30, champs[k].y + 30);
			verifie(actif && bas > champs[k].y - 30 && bas <= champs[k].y + 32, quoi);
			vueweb_taper(v, champs[k].tape);
			bool recu = titre(v, champs[k].attendu);
			snprintf(quoi, sizeof(quoi), "taper « %s » : la page reçoit le texte (titre « %s »)", champs[k].tape, vueweb_titre(v));
			verifie(recu, quoi);
		}
		vueweb_taper(v, "\b");
		verifie(titre(v, "num=4"), "retour arrière : un chiffre effacé (num=4)");
		{
			int s = saisies;
			vueweb_toucher(v, 0, 30, 180, 560, 30000);
			vueweb_toucher(v, 2, 30, 0, 0, 30070);
			for (int i = 0; i < 3000 && !(saisies > s && !saisie_actif); i++)
				boucle(10);
			verifie(saisies > s && !saisie_actif && !vueweb_saisie_active(v, NULL), "toucher hors des champs : le clavier est rendu");
		}

		/* point 5 : une page qui ne répond pas, puis une adresse injoignable */
		{
			int ech0 = echecs, ech = echecs;
			snprintf(u, sizeof(u), "http://127.0.0.1:%d/muet", port);
			gint64 t0 = g_get_monotonic_time();
			vueweb_charger(v, u);
			attendre(&echecs, ech);
			double s = (g_get_monotonic_time() - t0) / 1e6;
			const char *e = getenv("ZT_NAV_DELAI_S");
			snprintf(quoi, sizeof(quoi), "une page muette : arrêtée au bout de %.1f s (délai de l'essai : %s s), erreur « délai »", s, e ? e : "20");
			verifie(echecs > ech && vueweb_erreur(v) == VW_ERREUR_DELAI, quoi);
			verifie(vueweb_avancement(v) >= 1, "et plus de barre qui tourne");
			ech = echecs;
			vueweb_charger(v, "http://127.0.0.1:1/");
			attendre(&echecs, ech);
			verifie(vueweb_erreur(v) == VW_ERREUR_RESEAU, "une adresse injoignable : erreur « réseau » tout de suite");
			echecs = ech0;	/* (attendus : ne comptent pas dans le bilan final) */
			f = finis;
			snprintf(u, sizeof(u), "http://127.0.0.1:%d/lien.html", port);
			vueweb_charger(v, u);
			verifie(attendre(&finis, f) && vueweb_erreur(v) == VW_ERREUR_AUCUNE, "la page suivante se charge : plus d'erreur");
		}

		/* vingt onglets, trois vivants à la fois (comme l'appli) */
		struct vueweb *o[20] = { 0 };
		int web_max = 0;
		long ko_max = 0;
		for (int i = 0; i < 20; i++) {
			o[i] = vueweb_creer(false, &rappels, NULL);
			vueweb_placer(o[i], 0, 0, 360, 640);
			f = finis;
			vueweb_charger(o[i], i % 2 ? u_un : u_deux);
			attendre(&finis, f);
			if (i >= 3) {
				vueweb_detruire(o[i - 3]);
				o[i - 3] = NULL;
			}
			boucle(300);
			int w, r;
			long ko;
			processus(&w, &r, &ko);
			if (w > web_max)
				web_max = w;
			if (ko > ko_max)
				ko_max = ko;
		}
		int w, r;
		long ko;
		boucle(2000);
		processus(&w, &r, &ko);
		snprintf(quoi, sizeof(quoi), "20 onglets, 3 vivants : %d processus web au plus (à la fin %d, réseau %d), %ld Mo au plus pour eux, %ld Mo pour l'appli",
			 web_max, w, r, ko_max / 1024, rss_moi() / 1024);
		verifie(w <= 6, quoi);
		for (int i = 17; i < 20; i++)
			vueweb_detruire(o[i]);
	} else {
		printf("note : ESSAI_PORT absent, essais du serveur local sautés\n");
	}

	/* les réglages communs, appliqués à chaud */
	struct nav_reglages r;
	nav_reglages_defaut(&r);
	r.texte = 150;
	r.javascript = false;
	vueweb_appliquer(&r);
	f = finis;
	vueweb_recharger(v);
	verifie(attendre(&finis, f), "réglages appliqués (texte 150 %, JavaScript coupé), la page recharge");
	vueweb_detruire(v);
	verifie(echecs == 0, "aucun chargement en échec");
fin:
	printf("== essai-vueweb-wpe : %d OK, %d KO\n", ok, ko);
	return ko != 0;
}
