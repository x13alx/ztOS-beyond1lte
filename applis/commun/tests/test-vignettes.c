// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : le cache de vignettes. Une image demandée
 * arrive par le fil de travail (rappel `prete` sur le fil principal),
 * carrée, rognée au centre, au côté voulu, orientation EXIF comprise ; elle
 * est gardée sur disque avec la date de sa source, et relue de là ; une
 * date nouvelle la périme ; la mémoire est bornée ; un fichier qui n'est pas
 * une image n'est pas redemandé ; oublier, retirer.
 * Tout se passe dans un dossier d'essai qui sert de HOME.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "s06-dossier.h"
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <time.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include "zc.h"
#include "zc-vignettes-cles.h"
#include "s06-essai.h"


static int pretes;
static char derniere[512];

static void prete(const char *chemin)
{
	pretes++;
	snprintf(derniere, sizeof(derniere), "%s", chemin);
}

static char sources[6][600], corbeille[600];
static int arrivees[16], n_arrivees;
static bool chemin_de(uint64_t cle, char *sortie, size_t n)
{
	if (cle >= 6)
		return false;
	snprintf(sortie, n, "%s", sources[cle]);
	return true;
}
static void arrivee(uint64_t cle)
{
	if (n_arrivees < 16)
		arrivees[n_arrivees++] = (int)cle;
}

static int decodes;
static cairo_surface_t *decodeur_essai(uint64_t cle, int cote)
{
	(void)cote;
	decodes++;
	if (cle != 7)
		return NULL;
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 300, 100);
	cairo_t *cr = cairo_create(s);
	for (int k = 0; k < 3; k++) {
		cairo_set_source_rgb(cr, k == 0, k == 1, k == 2);
		cairo_rectangle(cr, k * 100, 0, 100, 100);
		cairo_fill(cr);
	}
	cairo_destroy(cr);
	return s;
}

/* une image de l × h : un tiers rouge, un tiers vert, un tiers bleu (de
 * gauche à droite, ou de haut en bas) */
static void image(const char *chemin, int l, int h, bool en_hauteur)
{
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, l, h);
	cairo_t *cr = cairo_create(s);
	for (int k = 0; k < 3; k++) {
		cairo_set_source_rgb(cr, k == 0, k == 1, k == 2);
		if (en_hauteur)
			cairo_rectangle(cr, 0, k * h / 3.0, l, h / 3.0 + 1);
		else
			cairo_rectangle(cr, k * l / 3.0, 0, l / 3.0 + 1, h);
		cairo_fill(cr);
	}
	cairo_destroy(cr);
	cairo_surface_write_to_png(s, chemin);
	cairo_surface_destroy(s);
}

static uint32_t pixel(cairo_surface_t *s, int x, int y)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + y * cairo_image_surface_get_stride(s) + x * 4, 4);
	return v & 0xffffff;
}

static bool proche(uint32_t p, uint32_t q)
{
	for (int d = 0; d <= 16; d += 8)
		if (abs((int)((p >> d) & 0xff) - (int)((q >> d) & 0xff)) > 24)
			return false;
	return true;
}

/* demander jusqu'à l'arrivée, au plus 5 s */
static cairo_surface_t *obtenir(const char *chemin, int64_t date)
{
	cairo_surface_t *s = NULL;
	for (int i = 0; i < 100 && !(s = zc_vignette(chemin, date)); i++)
		zc_travail_attendre(50);
	return s;
}

static int64_t date_de(const char *chemin)
{
	struct stat st;
	return stat(chemin, &st) == 0 ? (int64_t)st.st_mtime : -1;
}

static int fichiers_dans(const char *dossier)
{
	DIR *d = opendir(dossier);
	int n = 0;
	struct dirent *e;
	while (d && (e = readdir(d)))
		n += e->d_name[0] != '.';
	if (d)
		closedir(d);
	return n;
}

int main(void)
{
	const char *d = dossier_essai();
	char a[600], b[600], c[600], cache[600];

	/* ---- 0. sans init : rien ---- */
	VRAI(zc_vignette("/x.png", 1) == NULL, "sans init : NULL");
	VRAI(zc_init("essai-vignettes"), "zc_init");
	zc_vignettes_init(64, 3, prete);
	VRAI(zc_vignette("/x.png", 1) == NULL && zc_travail_en_attente() == 0, "sans fil de travail : rien n'est demandé");
	zc_travail_init();

	/* ---- 1. une image en largeur, rognée au centre ---- */
	snprintf(a, sizeof(a), "%s/large.png", d);
	image(a, 300, 200, false);              /* rouge 0..100, vert 100..200, bleu 200..300 */
	int64_t da = date_de(a);
	VRAI(zc_vignette(a, da) == NULL, "la première fois : pas encore là");
	VRAI(zc_travail_en_attente() == 1, "une demande");
	VRAI(zc_vignette(a, da) == NULL && zc_travail_en_attente() == 1, "redemandée : une seule demande");
	cairo_surface_t *s = obtenir(a, da);
	VRAI(s != NULL, "arrivée");
	VRAI(pretes == 1 && strcmp(derniere, a) == 0, "rappel prete une fois, avec le chemin");
	if (s) {
		VRAI(cairo_image_surface_get_width(s) == 64 && cairo_image_surface_get_height(s) == 64, "64 × 64");
		/* le carré du milieu de 300 × 200 : x de 50 à 250 ; rouge jusqu'à 100 (le quart gauche) */
		VRAI(proche(pixel(s, 4, 32), 0xff0000), "bord gauche rouge (%06x)", pixel(s, 4, 32));
		VRAI(proche(pixel(s, 32, 32), 0x00ff00), "milieu vert (%06x)", pixel(s, 32, 32));
		VRAI(proche(pixel(s, 59, 32), 0x0000ff), "bord droit bleu (%06x)", pixel(s, 59, 32));
	}
	snprintf(cache, sizeof(cache), "%s/.cache/ztos/essai-vignettes/vignettes", d);
	VRAI(fichiers_dans(cache) == 1, "gardée sur disque (%d fichier)", fichiers_dans(cache));

	/* ---- 2. une image en hauteur, et une petite (jamais agrandie au décodage) ---- */
	snprintf(b, sizeof(b), "%s/haute.png", d);
	image(b, 120, 360, true);
	s = obtenir(b, date_de(b));
	VRAI(s && proche(pixel(s, 32, 3), 0xff0000) == false && proche(pixel(s, 32, 32), 0x00ff00), "en hauteur : le milieu");
	snprintf(c, sizeof(c), "%s/petite.png", d);
	image(c, 30, 30, false);
	s = obtenir(c, date_de(c));
	VRAI(s && cairo_image_surface_get_width(s) == 30, "petite : gardée à sa taille (%d)", s ? cairo_image_surface_get_width(s) : 0);

	/* ---- 3. la mémoire est bornée (3) ; relue du disque ensuite ---- */
	char e[600];
	snprintf(e, sizeof(e), "%s/quatrieme.png", d);
	image(e, 80, 80, false);
	VRAI(obtenir(e, date_de(e)) != NULL, "une quatrième");
	/* la plus ancienne servie (a) est partie : la source effacée, le disque la rend */
	unlink(a);
	int avant = pretes;
	s = zc_vignette(a, da);
	VRAI(s == NULL, "partie de la mémoire");
	s = obtenir(a, da);
	VRAI(s && pretes == avant + 1 && proche(pixel(s, 32, 32), 0x00ff00), "relue du disque, sans la source");

	/* ---- 4. une date nouvelle périme ---- */
	image(a, 300, 200, true);               /* refaite, en hauteur cette fois */
	struct timespec t[2] = { { 0, UTIME_OMIT }, { (time_t)(da + 100), 0 } };
	utimensat(AT_FDCWD, a, t, 0);
	avant = pretes;
	s = zc_vignette(a, da + 100);
	VRAI(s != NULL, "date nouvelle : l'ancienne reste servie en attendant");
	for (int i = 0; i < 100 && pretes == avant; i++)
		zc_travail_attendre(50);
	s = zc_vignette(a, da + 100);
	VRAI(s && proche(pixel(s, 32, 4), 0xff0000) && proche(pixel(s, 32, 60), 0x0000ff), "la nouvelle image (%06x)", s ? pixel(s, 32, 4) : 0);

	/* ---- 5. pas une image ---- */
	snprintf(e, sizeof(e), "%s/texte.png", d);
	FILE *f = fopen(e, "w");
	fputs("pas une image", f);
	fclose(f);
	VRAI(zc_vignette(e, 5) == NULL, "texte : demandé");
	for (int i = 0; i < 20 && zc_travail_en_attente(); i++)
		zc_travail_attendre(50);
	VRAI(zc_vignette(e, 5) == NULL && zc_travail_en_attente() == 0, "texte : NULL, et pas redemandé");

	/* ---- 6. oublier ---- */
	int pretes_avant = pretes;
	char f1[600];
	for (int i = 0; i < 4; i++) {
		snprintf(f1, sizeof(f1), "%s/lot-%d.png", d, i);
		image(f1, 200, 200, false);
		zc_vignette(f1, date_de(f1));
	}
	zc_vignettes_oublier();
	for (int i = 0; i < 40 && zc_travail_en_attente(); i++)
		zc_travail_attendre(50);
	VRAI(zc_travail_en_attente() == 0, "oublier : plus rien en attente");
	VRAI(pretes - pretes_avant <= 2, "oublier : au plus celles déjà en route arrivent (%d)", pretes - pretes_avant);

	/* ---- 7. retirer ---- */
	int sur_disque = fichiers_dans(cache);
	zc_vignette_retirer(b);
	VRAI(fichiers_dans(cache) == sur_disque - 1, "retirer : le fichier du disque aussi");
	VRAI(zc_vignette(b, date_de(b)) == NULL, "retirer : plus en mémoire");
	zc_vignette_retirer(NULL);
	zc_vignette_retirer("/jamais/vue.png");
	VRAI(zc_vignette(NULL, 0) == NULL && zc_vignette("", 0) == NULL, "chemins vides");
	for (int i = 0; i < 40 && zc_travail_en_attente(); i++)
		zc_travail_attendre(50);

	/* ---- 8. un JPEG tourné par son EXIF (s'il se fabrique ici) ---- */
	GdkPixbuf *pb = gdk_pixbuf_new_from_file(c, NULL);
	if (pb) {
		snprintf(e, sizeof(e), "%s/tourne.jpg", d);
		/* gdk-pixbuf n'écrit pas d'orientation : l'essai se contente d'un JPEG
		 * ordinaire, l'orientation est appliquée par gdk_pixbuf_apply_embedded_orientation */
		bool ok = gdk_pixbuf_save(pb, e, "jpeg", NULL, "quality", "90", NULL);
		g_object_unref(pb);
		if (ok) {
			s = obtenir(e, date_de(e));
			VRAI(s && cairo_image_surface_get_width(s) == 30, "JPEG décodé");
		}
	}

	/* ---- 9. par clé (la Galerie) : deux tailles, corbeille, référence, ordre, budget ---- */
	snprintf(corbeille, sizeof(corbeille), "%s/Trash/files", d);
	zc_creer_dossier(corbeille);
	for (int i = 0; i < 6; i++) {
		snprintf(sources[i], sizeof(sources[i]), "%s/%s/cle-%d.png", d, i == 3 ? "Trash/files" : ".", i);
		image(sources[i], 600, 400, false);
	}
	zc_vignettes_cles_init(chemin_de, arrivee, 3 * 256 * 256 * 4 + 1000);
	cairo_surface_t *k = zc_vignette_cle(1, 256, 7);
	VRAI(k == NULL, "clé : demandée");
	for (int i = 0; i < 100 && !(k = zc_vignette_cle(1, 256, 7)); i++)
		zc_travail_attendre(50);
	VRAI(k && cairo_image_surface_get_width(k) == 256, "clé 1 à 256");
	VRAI(k && cairo_surface_get_reference_count(k) >= 2, "une référence rendue (%u)", k ? cairo_surface_get_reference_count(k) : 0);
	if (k)
		cairo_surface_destroy(k);
	for (int i = 0; i < 100 && !(k = zc_vignette_cle(1, 512, 7)); i++)
		zc_travail_attendre(50);
	VRAI(k && cairo_image_surface_get_width(k) == 400, "clé 1 à 512 : 400 (jamais agrandie)");
	if (k)
		cairo_surface_destroy(k);
	for (int i = 0; i < 100 && !(k = zc_vignette_cle(3, 256, 7)); i++)
		zc_travail_attendre(50);
	VRAI(k != NULL, "dans la corbeille : trouvée par l'appli");
	if (k)
		cairo_surface_destroy(k);
	VRAI(zc_vignette_cle(9, 256, 7) == NULL, "clé sans fichier : demandée");
	for (int i = 0; i < 20 && zc_travail_en_attente(); i++)
		zc_travail_attendre(50);
	VRAI(zc_vignette_cle(9, 256, 7) == NULL && zc_travail_en_attente() == 0, "clé sans fichier : pas redemandée");
	/* l'ordre : la dernière demande d'abord */
	n_arrivees = 0;
	zc_vignette_cle(2, 256, 7);              /* part tout de suite au fil */
	zc_vignette_cle(4, 256, 7);
	zc_vignette_cle(5, 256, 7);
	zc_vignette_cle(5, 256, 7);              /* deux fois : une seule demande */
	for (int i = 0; i < 100 && n_arrivees < 3; i++)
		zc_travail_attendre(50);
	VRAI(n_arrivees == 3 && arrivees[0] == 2 && arrivees[1] == 5 && arrivees[2] == 4, "ordre : 2, puis la dernière demandée (5), puis 4 (%d : %d %d %d)",
		n_arrivees, arrivees[0], arrivees[1], arrivees[2]);
	/* le budget : trois de 256 au plus ; la plus ancienne servie (1, 3) est partie */
	VRAI(zc_vignette_cle(1, 256, 7) == NULL, "budget : la plus ancienne est partie");
	char kd[700];
	snprintf(kd, sizeof(kd), "%s/.cache/ztos/essai-vignettes/vignettes/k%016llx-256.jpg", d, 2ULL);
	VRAI(access(kd, F_OK) == 0, "sur disque : k<clé>-<côté>.jpg");
	zc_vignette_cle_retirer(2);
	VRAI(access(kd, F_OK) != 0, "retirer une clé : le disque aussi");
	zc_vignettes_echecs_oublier();
	VRAI(zc_vignette_cle(9, 256, 7) == NULL && zc_travail_en_attente() == 1, "échecs oubliés : redemandée");
	for (int i = 0; i < 40 && zc_travail_en_attente(); i++)
		zc_travail_attendre(50);

	/* ---- 10. un décodeur de l'appli (une vidéo) : avant gdk-pixbuf ---- */
	zc_vignettes_decodeur(decodeur_essai);
	cairo_surface_t *dv = NULL;
	for (int i = 0; i < 100 && !(dv = zc_vignette_cle(7, 256, 3)); i++)
		zc_travail_attendre(50);
	VRAI(dv && cairo_image_surface_get_width(dv) == 100 && cairo_image_surface_get_height(dv) == 100,
		"décodeur : le carré du milieu d'une image de 300 × 100 (%d)", dv ? cairo_image_surface_get_width(dv) : 0);
	if (dv) {
		unsigned char *px = cairo_image_surface_get_data(dv);
		uint32_t milieu;
		memcpy(&milieu, px + 50 * cairo_image_surface_get_stride(dv) + 50 * 4, 4);
		VRAI(proche(milieu & 0xffffff, 0x00ff00), "décodeur : le tiers du milieu (vert, %06x)", milieu & 0xffffff);
		cairo_surface_destroy(dv);
	}
	VRAI(decodes == 1, "décodeur appelé une fois (%d)", decodes);
	cairo_surface_t *ds = NULL;
	for (int i = 0; i < 100 && !(ds = zc_vignette_cle(4, 256, 8)); i++)
		zc_travail_attendre(50);
	VRAI(ds != NULL && decodes == 2, "décodeur qui rend NULL : gdk-pixbuf prend la suite");
	if (ds)
		cairo_surface_destroy(ds);
	zc_vignettes_decodeur(NULL);

	fin_dossier_essai();
	BILAN("test-vignettes");
}
