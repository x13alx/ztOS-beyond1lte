// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : ce que les pages, les vignettes, le fil de balayage,
 * main.c et les tests partagent. La couche de données est dans gal.h.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef GALERIE_ECRAN_H
#define GALERIE_ECRAN_H

#include "zc.h"
#include "gal.h"

/* Les quatre premières pages sont les onglets de la barre du bas. */
enum { P_CHRONO, P_ALBUMS, P_LIEUX, P_PARAMS, P_ALBUM, P_CORBEILLE, P_NOM, P_VUE, P_EDIT, P_NOMBRE };

/* Ce qu'un toucher donne à .activate (et .hold) ; dans l'en-tête pour les tests. */
enum { ACT_TUILE = 1, ACT_ALBUM, ACT_NOUVEL, ACT_MENU, ACT_MENU_FERME, ACT_CORBEILLE,
	ACT_CAPTURES, ACT_APPLIS, ACT_VIDER, ACT_NOM_CHAMP, ACT_NOM_OK, ACT_ONGLET, ACT_VIDEO_MUET,
	/* la visionneuse (ecran-vue.c) */
	ACT_V_PARTAGER, ACT_V_FAVORI, ACT_V_MODIFIER, ACT_V_SUPPRIMER, ACT_V_PLUS, ACT_V_INFOS,
	ACT_V_LIGNE, ACT_V_FERMER, ACT_V_VOLET_FERMER, ACT_V_EFFACER,
	/* la retouche (ecran-retouche.c) */
	ACT_E_ROGNER, ACT_E_PIVOTER, ACT_E_RETOURNER, ACT_E_ANNULER, ACT_E_ENREGISTRER, ACT_E_LIGNE,
	ACT_E_FERMER,
	/* la corbeille commune (zc-corbeille-vue) */
	ACT_CV_LIGNE, ACT_CV_RESTAURER, ACT_CV_SUPPRIMER, ACT_CV_PLUS };
/* Les lignes du menu « enregistrer » de la retouche. */
enum { EDIT_COPIE, EDIT_REMPLACER };
/* Les lignes du menu « … » de la visionneuse. */
enum { VUE_DETAILS, VUE_ALBUM, VUE_RENOMMER, VUE_FOND, VUE_FOND_VERROU, VUE_DIAPORAMA };
/* L'ordre des lignes du menu d'une tuile de la chronologie ou d'un album. */
enum { MENU_FAVORI, MENU_DANS_ALBUM, MENU_JETER, MENU_RETIRER };
/* Celui du « … » de la corbeille. */
enum { CV_TOUT, CV_VIDER };

#define BARRE_H		60.0	/* la barre des onglets, en bas */

extern struct zmc_app galerie_appli;	/* `fixed` suit la page devant */
bool galerie_page_fixe(int page);	/* une page qui ne défile jamais */
/* ecran-note.c : une note passagère au bas de l'écran (format ZT_, un %s). */
void galerie_noter(const char *format, const char *arg);
const char *galerie_note(void);		/* la note montrée, ou NULL */
void galerie_note_effacer(void);
void note_par_dessus(void);		/* depuis .overlay */
/* Essais : un écran simulé pour la visionneuse et la retouche (vue_essai_ecran). */
extern bool galerie_ecran_simule;
/* La barre des onglets, `actif` en blanc, son haut à l'origine. */
void galerie_barre(cairo_t *cr, double largeur, int actif);
/* Combien d'éléments montre une page (médias, ou albums pour P_ALBUMS). */
int galerie_compte(int page);
int galerie_colonnes(void);
/* Pour la visionneuse : la base de l'appli, la liste d'une page (chronologie,
 * album), les albums, l'ouverture de la page du nom pour un nouvel album. */
struct gal *galerie_base(void);
bool galerie_liste(int page, const struct gal_item **v, int *n);
const struct gal_album *galerie_albums(int *n);
void galerie_nouvel_album(int64_t media, int retour);
void galerie_renommer_media(int64_t media, const char *actuel, int retour);
void galerie_montrer(int page, int item);	/* au retour, l'item en haut de la grille */
bool galerie_muet(void);			/* « son coupé au démarrage » */
/* Le pincement de la grille (B9), au contrat du rappel .pinch du cœur
 * (correctif 0301) : 3 à 6 tuiles par ligne, un cran par 1,25 ou 0,8. */
bool galerie_pincer(int phase, double rapport, double cx, double cy);
/* zc_init, la langue, la base, les deux fils. -1 : la base ne s'ouvre pas
 * (l'appli tourne quand même et le dit). */
int galerie_init(void);
void galerie_fin(void);
/* Relit les listes dans la base (ce que fait l'appli quand le balayage a
 * trouvé du nouveau) ; pour les tests, qui n'ont pas de boucle. */
void galerie_recharger(void);

/* ---- ecran-images.c ----
 * Les vignettes sont celles du cache commun (zc_vignette_cle : clé =
 * identifiant, version = gal_item.version) ; ici, ce qui le branche et
 * l'image entière de la visionneuse. */
/* `pretes` : sur le fil de la boucle, à chaque vignette ou image arrivée. */
int vig_init(const struct gal_lieux *l, void (*pretes)(void));
void vig_fin(void);
/* L'image entière (à la taille du cadre), ou NULL : elle est alors demandée.
 * Une référence, à rendre par cairo_surface_destroy. */
cairo_surface_t *vig_entiere(uint32_t id);
void vig_cadre(int lpx, int hpx);	/* le cadre des images entières, en pixels */
void vig_oublier(void);			/* ce qui est demandé et pas encore fait */
void vig_retirer(uint32_t id);		/* média modifié ou supprimé : mémoire et disque */
void vig_echecs_oublier(void);		/* retenter ce qui avait échoué */
void vig_attendre(void);		/* essais : jusqu'à ce que tout soit fait */
/* Une image entière arrivée : `f(id)` au lieu de `pretes` (la visionneuse ne
 * redessine sa page que pour l'image qu'elle montre). */
void vig_entieres_rappel(void (*f)(uint32_t id));
/* Son aperçu au quart (référence), ou NULL. */
cairo_surface_t *vig_apercu(uint32_t id);
/* Le GPU, sur le fil de la boucle seulement (depuis .overlay) : remplit par
 * bandes les textures des images `ids`, dans cet ordre, pendant `budget_ms`
 * au plus (une bande au moins) ; vrai s'il en reste à faire. */
bool vig_televerser(const uint32_t *ids, int n, double budget_ms);
/* La texture pleine de l'image (et sa taille en pixels), ou 0. */
unsigned vig_texture(uint32_t id, int *w, int *h);
bool vig_gpu_textures(void);		/* les textures à nous marchent */
/* Ce que les textures demandent au GPU : par défaut le cœur
 * (zmc_gpu_texture_new et _free) et GL (glBindTexture, glPixelStorei,
 * glTexSubImage2D, glGetError, par zmc_gpu_proc). vig_gpu_essai : un GPU
 * simulé pour les essais au banc (NULL : revenir au vrai). */
struct vig_gpu {
	unsigned (*nouvelle)(int w, int h);
	void (*liberer)(unsigned tex);
	void (*lier)(unsigned cible, unsigned tex);
	void (*ranger)(unsigned nom, int valeur);
	void (*bande)(unsigned cible, int niveau, int x, int y, int l, int h, unsigned format,
		unsigned type, const void *px);
	unsigned (*erreur)(void);
};
void vig_gpu_essai(const struct vig_gpu *g);
/* (essais) des lignes d'une image cairo RGB24 en octets R, V, B, A */
void vig_bande_rgba(cairo_surface_t *s, int y, int n, unsigned char *sortie);

/* ---- ecran-vue.c : la visionneuse (B10 à B12) ---- */
void vue_init(void);
void vue_fin(void);
/* Ouvre la visionneuse sur l'item `i` de la liste de `page`. */
void vue_ouvrir(int page, int i);
void vue_resynchroniser(void);	/* la liste a changé (galerie_recharger) */
double vue_dessiner(cairo_t *cr);
void vue_activer(int action, int arg);
bool vue_retour(void);
bool vue_doigt(int phase, int id, double x, double y, uint32_t quand);
bool vue_pincer(int phase, double rapport, double cx, double cy);
void vue_par_dessus(void);
/* pour les essais */
/* `entieres_au_coeur` : images entières données au cœur (zmc_gpu_quad) pendant
 * un geste, chacune envoyée en entier au GPU dans l'image d'écran où elle
 * paraît ; `textures` et `apercus` : photos posées par leur texture pleine,
 * par leur aperçu (depuis l'ouverture). */
struct vue_etat { uint32_t id; int i, n; bool immersif, volet, menu, diaporama; double zoom;
	int entieres_au_coeur, textures, apercus; };
const struct vue_etat *vue_etat(void);
/* Essais : un écran simulé. Les animations et la minuterie de la visionneuse
 * prennent le chemin du téléphone ; l'essai fait passer les images d'écran
 * (pas de l'animation puis .overlay, chacune mesurée) et les tics. */
void vue_essai_ecran(bool on);
int vue_essai_images(int max, double *pire_ms);
bool vue_essai_minuterie(void);
int vue_essai_redessins(void);
const char *vue_essai_commande(void);	/* la dernière commande lancée (Paramètres) */
double vue_essai_octets_max(void);	/* le plus gros envoi au GPU d'une image en mouvement */

/* ---- ecran-retouche.c : rogner, pivoter, retourner (B13) ---- */
bool retouche_possible(const char *format);
void retouche_ouvrir(uint32_t id, const char *chemin, const char *format, int retour);
double retouche_dessiner(cairo_t *cr);
void retouche_activer(int action, int arg);
bool retouche_retour(void);
bool retouche_doigt(int phase, int id, double x, double y, uint32_t quand);
/* Depuis .overlay : le cadre de rognage sur le GPU (voile, traits, coins) ;
 * le déplacer ne redessine pas la page. */
void retouche_par_dessus(void);
int retouche_essai_redessins(void);	/* essais : pages redessinées depuis l'ouverture */
void retouche_cadre(double *x, double *y, double *w, double *h);	/* l'image, à l'écran */
const struct gal_retouche *retouche_etat(void);
const char *retouche_chemin(void);
const char *retouche_avis(void);	/* la phrase dite après un enregistrement manqué, ou NULL */

/* ---- ecran-video.c : la vidéo par libmpv ---- */
struct video_etat {
	double position, duree;	/* secondes */
	int largeur, hauteur;	/* image affichée, pixels de la vidéo */
	bool lecture, fin, erreur;
};
bool video_ouvrir(const char *chemin, bool muet);	/* chargée en pause */
void video_fermer(void);
bool video_ouverte(void);
const struct video_etat *video_etat(void);
void video_lecture(bool lire);
/* Rend l'image courante dans *s (créée ou refaite à lpx × hpx) si elle est
 * nouvelle ou si la taille change : vrai si elle a été rendue. */
bool video_image(cairo_surface_t **s, int lpx, int hpx);
void video_rappel(void (*nouvelle)(void));	/* sur la boucle, à chaque événement */
void video_pomper(void);			/* essais : lire les événements sans boucle */
/* La voie OpenGL (option GALERIE_VIDEO_GL, à 0 ; cible 0307 du cœur) : vrai
 * si le lecteur ouvert rend par OpenGL ; video_gl_rendre puis video_gl_poser,
 * tous deux depuis .overlay. Sans l'option : toujours faux, rien. */
bool video_gl(void);
bool video_gl_rendre(int lpx, int hpx);
void video_gl_poser(const double coins[4][3]);
/* Une image d'une vidéo, à `cote` pixels sur le petit côté (pour sa vignette ;
 * sur n'importe quel fil, bloquant, 4 s au plus). NULL en cas d'échec. */
cairo_surface_t *video_vignette(const char *chemin, int cote);

/* ---- ecran-travail.c ----
 * Le balayage et l'extraction, sur un fil à part avec sa propre connexion à
 * la base ; la surveillance des dossiers (inotify). */
/* `nouvelles` est appelée sur le fil de la boucle : `change` quand la base a
 * changé, `fini` quand le fil n'a plus rien à faire. */
int travail_init(const struct gal_lieux *l, void (*nouvelles)(bool change, bool fini));
void travail_fin(void);
void travail_balayer(void);		/* demande un balayage (sans attendre) */
void travail_attendre(void);		/* tests : jusqu'à la fin du balayage */
/* Pose la surveillance sur les racines et les dossiers connus de la base. */
void travail_surveiller(struct gal *g);

#endif
