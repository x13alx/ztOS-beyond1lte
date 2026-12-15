// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : types et fonctions de la couche de données (index SQLite,
 * balayage, lecture des en-têtes et de l'EXIF, albums, corbeille).
 * Rien ici ne dessine : tout se teste sans écran.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef GAL_H
#define GAL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sqlite3.h>

#define GAL_VERSION_SCHEMA	1
#define GAL_VERSION_META	1	/* monte quand l'extraction lit un champ de plus */
#define GAL_ID_APPLICATION	0x7a744741	/* « ztGA » */
#define GAL_JOURS_CORBEILLE	30

enum { GAL_PHOTO = 1, GAL_VIDEO = 2, GAL_ANIMEE = 3 };
enum { GAL_A_LIRE = 0, GAL_LU = 1, GAL_ILLISIBLE = 2 };
enum { GAL_DATE_FICHIER = 0, GAL_DATE_EXIF = 1, GAL_DATE_CONTENEUR = 2, GAL_DATE_NOM = 3 };
enum { GAL_DOSSIER_ORDINAIRE = 0, GAL_DOSSIER_APPAREIL = 1, GAL_DOSSIER_CAPTURES = 2,
	GAL_DOSSIER_APPLIS = 3 };

/* Les dossiers où la galerie lit et écrit. Tous absolus. */
struct gal_lieux {
	char *maison;		/* dossier personnel : les chemins de la base lui sont relatifs */
	char *donnees;		/* ~/.local/share/ztos/galerie */
	char *cache;		/* ~/.cache/ztos/galerie */
	char *corbeille;	/* ~/.local/share/Trash (corbeille XDG, commune au système) */
};

struct gal {
	sqlite3 *db;
	struct gal_lieux l;
	int maison_fd;
	bool lecture_seule;	/* base plus récente que le programme */
};

/* ---- gal-base.c ---- */
/* Remplit les lieux d'après HOME, XDG_DATA_HOME et XDG_CACHE_HOME. */
int gal_lieux_defaut(struct gal_lieux *l);
void gal_lieux_liberer(struct gal_lieux *l);
/* Ouvre (et crée ou migre) la base. `l` est recopié. 0, ou -1 avec un message
 * sur stderr. Une base plus récente que le programme s'ouvre en lecture seule. */
int gal_ouvrir(struct gal *g, const struct gal_lieux *l);
void gal_fermer(struct gal *g);
int gal_reglage_entier(struct gal *g, const char *cle, int defaut);
int gal_reglage_poser(struct gal *g, const char *cle, int valeur);
/* Les vignettes d'un média qui change ou s'en va : c'est l'appli qui sait
 * où elles sont (le cache commun, zc-vignettes-cles) ; elle pose ce rappel.
 * Sans lui, rien. Peut être appelé du fil de balayage. */
extern void (*gal_vignette_oubli)(int64_t id);
void gal_vignettes_oter(const struct gal *g, int64_t id);
/* Chemin d'un média relatif au dossier personnel (octets, terminé par 0).
 * Rend sa longueur, -1 si le média n'existe pas. */
int gal_chemin(struct gal *g, int64_t id, char *sortie, size_t n);
/* Identifiant du dossier `chemin` (relatif), créé s'il manque. -1 : erreur. */
int64_t gal_dossier(struct gal *g, const char *chemin, size_t n, int64_t passe);
int gal_genre_dossier(const char *chemin, size_t n);
int gal_exec(struct gal *g, const char *sql);
int gal_mkdir_p(const char *chemin, int mode);

/* ---- gal-temps.c ---- */
/* Secondes depuis 1970 d'une date civile, sans fuseau (heure « vécue »). */
int64_t gal_civil(int an, int mois, int jour, int h, int mi, int s);
void gal_civil_inverse(int64_t t, int *an, int *mois, int *jour, int *h, int *mi, int *s);
/* Un instant UTC vu dans le fuseau du téléphone, en secondes « vécues ». */
int64_t gal_local(int64_t utc);
int gal_mois(int64_t vecu);		/* AAAAMM */
/* Date lue dans un nom de fichier (IMG_20261208_143210, IMG_261208_143210,
 * Screenshot_20261208_143210…). 0 : aucune. */
int64_t gal_date_du_nom(const char *nom, size_t n);

/* ---- gal-exif.c et gal-format.c ---- */
struct gal_meta {
	int genre;		/* GAL_PHOTO… ; 0 : format inconnu */
	char format[8];		/* « jpeg », « png », « heic », « mp4 »… */
	int largeur, hauteur;	/* 0 : inconnues */
	int orientation;	/* EXIF 1 à 8 */
	int64_t duree_ms;	/* -1 : inconnue ou sans objet */
	int64_t date;		/* secondes vécues ; 0 : aucune dans le fichier */
	int date_source;
	bool a_lieu;
	double lat, lon;
	/* pour le volet des détails ; vides ou 0 si absents */
	char marque[40], modele[48], objectif[48];
	double ouverture, pose, focale;	/* f/N, secondes, millimètres */
	int iso;
};
/* Lit un bloc TIFF/EXIF (il commence par « II » ou « MM ») et complète `m`. */
void gal_exif_lire(const uint8_t *bloc, size_t n, struct gal_meta *m);
/* Lit l'en-tête du fichier ouvert : format réel, dimensions, EXIF, durée.
 * 0 si le format est reconnu, -1 sinon (`m->genre` vaut alors 0). */
int gal_format_lire(int fd, struct gal_meta *m);
/* Genre d'après l'extension seule (pour le balayage, sans ouvrir) ; 0 : pas un média. */
int gal_genre_extension(const char *nom, size_t n);
/* Coordonnées de Mercator sur 30 bits. */
void gal_mercator(double lat, double lon, int64_t *mx, int64_t *my);

/* ---- gal-balayage.c ---- */
struct gal_bilan {
	int nouveaux, modifies, deplaces, disparus, inchanges, dossiers;
	int jetes;	/* partis dans la corbeille commune depuis une autre appli */
};
/* Balayage différentiel des racines, dans une seule transaction. `arret`
 * (peut être NULL) est relu entre deux dossiers : vrai, tout est annulé. */
int gal_balayer(struct gal *g, struct gal_bilan *b, const volatile bool *arret);
/* Lit jusqu'à `max` médias en attente (les plus récents d'abord). Rend le
 * nombre lu, 0 quand il n'en reste plus, -1 en cas d'erreur. */
int gal_extraire(struct gal *g, int max, const volatile bool *arret);

/* ---- gal-index.c ---- */
enum { GAL_BIT_FAVORI = 1, GAL_BIT_V256 = 2, GAL_BIT_V512 = 4, GAL_BIT_LIEU = 8,
	GAL_BIT_PAIRE = 16 };
/* Un média dans une liste affichée : 24 octets, pas de chemin. */
struct gal_item {
	int64_t date;		/* date_tri ; dans la corbeille : date de mise à la corbeille */
	uint32_t id;
	uint32_t version;	/* date de modification du fichier (secondes) : celle de sa vignette */
	uint16_t duree_s;	/* vidéos : durée plafonnée à 65 535 s ; 0 sinon */
	uint8_t genre, bits;
};
enum { GAL_F_TOUT, GAL_F_APPAREIL, GAL_F_CAPTURES, GAL_F_APPLIS, GAL_F_VIDEOS,
	GAL_F_FAVORIS, GAL_F_DOSSIER, GAL_F_ALBUM, GAL_F_CORBEILLE, GAL_F_CASE };
struct gal_filtre {
	int type;
	int64_t ref;		/* dossier ou album */
	bool sans_captures, sans_applis;	/* réglages de la chronologie */
	int64_t x0, x1, y0, y1;	/* GAL_F_CASE : rectangle de Mercator, bornes comprises */
};
struct gal_liste { struct gal_item *v; int n; };
int gal_lister(struct gal *g, const struct gal_filtre *f, struct gal_liste *l);
void gal_liste_liberer(struct gal_liste *l);
/* Nombre de médias du filtre et le plus récent (0 s'il n'y en a pas). */
int gal_compter(struct gal *g, const struct gal_filtre *f, int *n, uint32_t *recent);

/* Mise en page de la grille : des sections (aujourd'hui, puis un mois), et
 * des rangées qui sont soit un en-tête, soit jusqu'à `colonnes` tuiles. */
struct gal_section { int debut, n; int cle; };	/* cle : AAAAMM, 0 = aujourd'hui */
struct gal_rangee { int section; int debut, n; };	/* n = 0 : en-tête de la section */
struct gal_page {
	struct gal_section *sections; int n_sections;
	struct gal_rangee *rangees; int n_rangees;
	int colonnes;
};
/* `aujourdhui` : secondes vécues de maintenant ; 0 : pas de section « aujourd'hui ».
 * `sections` faux : une grille sans en-tête (corbeille, case de la carte). */
int gal_page_calculer(const struct gal_liste *l, int colonnes, int64_t aujourdhui,
	bool sections, struct gal_page *p);
void gal_page_liberer(struct gal_page *p);
int gal_page_rangee_de(const struct gal_page *p, int item);	/* -1 : hors liste */

enum { GAL_ALB_APPAREIL, GAL_ALB_CAPTURES, GAL_ALB_APPLIS, GAL_ALB_VIDEOS, GAL_ALB_FAVORIS,
	GAL_ALB_DOSSIER, GAL_ALB_PERSO };
struct gal_album {
	int type;
	int64_t ref;		/* dossier ou album */
	char nom[96];		/* UTF-8 ; vide pour les albums automatiques (nom donné par l'appli) */
	int n;
	uint32_t couverture;	/* 0 : aucune */
	uint32_t couv_version;	/* la version (date de modification) de la couverture */
};
/* Albums automatiques non vides, dossiers, puis albums de l'utilisateur. */
int gal_albums(struct gal *g, struct gal_album **v, int *n);
void gal_album_filtre(const struct gal_album *a, struct gal_filtre *f);
int64_t gal_album_creer(struct gal *g, const char *nom);	/* -1 : nom vide ou déjà pris */
int gal_album_renommer(struct gal *g, int64_t album, const char *nom);
int gal_album_supprimer(struct gal *g, int64_t album);	/* les médias restent */
int gal_album_ajouter(struct gal *g, int64_t album, int64_t media);
int gal_album_retirer(struct gal *g, int64_t album, int64_t media);
int gal_album_couverture(struct gal *g, int64_t album, int64_t media);	/* 0 : le plus récent */
int gal_favori(struct gal *g, int64_t media, bool favori);

/* ---- gal-nettoyer.c ---- */
/* Le format (gal_meta.format) se nettoie-t-il sans perte ? JPEG et PNG. */
bool gal_nettoyable(const char *format);
/* Écrit à côté de `chemin` (absolu) une copie sans métadonnées, nommée
 * « nom (suffixe).ext » (ou « nom (suffixe 2).ext »…), datée comme
 * l'original ; l'orientation d'un JPEG est gardée. 0 et le chemin de la copie
 * dans `sortie` ; -1 sinon, et rien n'est laissé sur le disque. */
int gal_nettoyer(const char *chemin, const char *suffixe, char *sortie, size_t n);
/* Les pièces de l'écriture sûre, pour la retouche aussi. */
struct stat;
uint8_t *gal_lire_tout(const char *chemin, size_t *n, struct stat *st);	/* à libérer */
/* Écrit `d` sous `nom` dans `dossier` : fichier provisoire, fsync, puis
 * renommage sans jamais remplacer ; mode et dates pris sur `modele`. */
int gal_ecrire_a_cote(const char *dossier, const char *nom, const void *d, size_t n,
	const struct stat *modele);
int gal_coupe_chemin(const char *chemin, char *dossier, size_t nd, char *nom, size_t nn);
int gal_nom_libre(int dfd, const char *nom, const char *suffixe, char *sortie, size_t n);
/* Le même JPEG avec une autre étiquette d'orientation : changée, ajoutée à
 * l'EXIF si elle y manque, ou un EXIF réduit à elle s'il n'y en a pas ; sans
 * perte. -1 si l'EXIF est mal formé. *sortie à libérer. */
int gal_jpeg_orienter(const uint8_t *d, size_t n, int orientation, uint8_t **sortie, size_t *ns);
/* Reporte l'EXIF de l'original `src` (JPEG ou PNG) dans sa retouche `d`
 * (JPEG ou PNG) : date, lieu, appareil gardés ; orientation posée à 1 (les
 * pixels sont droits), vignette EXIF plus pointée. 0 et *sortie (à libérer) ;
 * 1 : l'original n'a pas d'EXIF ; -1 : erreur. */
int gal_exif_reporter(const uint8_t *src, size_t nsrc, const uint8_t *d, size_t n, uint8_t **sortie, size_t *ns);

/* ---- gal-fichier.c ---- */
bool gal_nom_valide(const char *nom);	/* non vide, sans « / », ne commence pas par « . » */
/* Renomme le fichier d'un média vivant dans son dossier (et la vidéo d'une
 * photo animée avec lui). 0 ; -2 si le nom est déjà pris ; -1 sinon. */
int gal_renommer(struct gal *g, int64_t id, const char *nouveau);
/* Pose `chemin` (absolu) comme fond d'Accueil, ou de l'écran de verrouillage,
 * dans ~/.config/ztmetro/config, comme Paramètres. Ne prévient pas le shell. */
int gal_fond_poser(const char *maison, bool verrouillage, const char *chemin);

/* ---- gal-retouche.c (B13) ---- */
/* Ce que l'utilisateur a fait, sur l'image droite : `quarts` quarts de tour
 * dans le sens des aiguilles, puis un miroir gauche-droite si `miroir`, puis
 * le rognage (x0, y0, x1, y1 : parts de 0 à 1 de l'image ainsi tournée). */
struct gal_retouche { int quarts; bool miroir; double x0, y0, x1, y1; };
void gal_retouche_neutre(struct gal_retouche *r);
bool gal_retouche_vide(const struct gal_retouche *r);
bool gal_retouche_rognee(const struct gal_retouche *r);
void gal_retouche_pivoter(struct gal_retouche *r);	/* un quart de tour, rognage compris */
void gal_retouche_retourner(struct gal_retouche *r);	/* miroir, rognage compris */
/* L'orientation EXIF qui montre l'image d'orientation `o` retouchée ainsi. */
int gal_orientation_composee(int o, const struct gal_retouche *r);
/* Le format de sortie d'une retouche de `format` : « jpeg » ou « png » ; les
 * autres formats (HEIC, AVIF, WEBP, GIF…) donnent une copie en JPEG. */
const char *gal_retouche_format(const char *format);
/* Écrit la retouche de `src` dans `dossier`/`nom` (jamais par-dessus un
 * fichier) : sans perte pour un JPEG non rogné (orientation seule) et pour un
 * PNG ; sinon décodée, transformée, réenregistrée en JPEG de qualité 92.
 * Dates du fichier d'origine gardées. 0, ou -1 et rien n'est laissé. */
int gal_retoucher(const char *src, const struct gal_retouche *r, const char *dossier, const char *nom);

/* ---- gal-corbeille.c ---- */
int gal_corbeille_jeter(struct gal *g, int64_t media);
int gal_corbeille_restaurer(struct gal *g, int64_t media);
int gal_corbeille_supprimer(struct gal *g, int64_t media);	/* définitif */
int gal_corbeille_vider(struct gal *g);
/* À l'ouverture de l'appli : supprime ce qui a plus de 30 jours et remet
 * d'accord la base et le dossier (un fichier restauré ou supprimé depuis
 * Fichiers). Rend le nombre de médias supprimés. */
int gal_corbeille_purger(struct gal *g, int64_t maintenant_utc);
/* Remet d'accord la base et la corbeille commune (un média restauré ou
 * supprimé depuis Fichiers) ; rend le nombre de médias changés. */
int gal_corbeille_accorder(struct gal *g);
/* Note dans la base qu'un média est à la corbeille sous `nom` (dans une
 * transaction ouverte, ou dans la sienne). */
int gal_corbeille_noter(struct gal *g, int64_t media, const char *rel, const char *nom, int64_t quand);

#endif
