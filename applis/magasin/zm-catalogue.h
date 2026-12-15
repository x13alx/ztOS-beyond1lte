// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : le modèle, sans dessin ni réseau. Le filtre du dépôt (le même
// fichier que Flatpak lit), le catalogue AppStream que Flatpak télécharge
// lui-même pour le dépôt, la recherche, les applis installées pour
// l'utilisateur. Dépend de glib et gio seulement (déjà là avec libflatpak).
// Étude : docs/etudes/etude-06-logiciels-magasin.md, 7.1, « Ce que le
// nouveau Store fait » ; Q1 (par utilisateur), Q3 (liste à nous).
#ifndef ZM_CATALOGUE_H
#define ZM_CATALOGUE_H

#include <stdbool.h>
#include <stdint.h>

/* ---- filtre (format de flatpak remote-add --filter) ----
 * « deny » ou « allow », puis un début de référence « [app/|runtime/]ID[/ARCH[/BRANCHE]] » ;
 * les parties absentes à la fin valent tout ; « * » vaut tout dans sa partie.
 * Tout est permis, sauf ce qu'une règle « deny » refuse et qu'aucune règle
 * « allow » ne permet. */
struct zm_regle {
	bool permet;
	int genre;		/* 0 : les deux ; 1 : app ; 2 : runtime */
	char *parties[3];	/* id, arch, branche ; NULL : tout */
};
struct zm_filtre {
	struct zm_regle *regles;
	int n;
};
/* Lit le fichier. Rend 0, ENOENT, ou EINVAL (ligne inconnue : le filtre
 * entier est refusé, comme Flatpak le ferait). */
int zm_filtre_lit(struct zm_filtre *f, const char *chemin);
void zm_filtre_libere(struct zm_filtre *f);
/* ref : « app/ID/ARCH/BRANCHE » (ou moins de parties). */
bool zm_filtre_permet(const struct zm_filtre *f, const char *ref);

/* ---- catalogue ---- */
struct zm_appli {
	char *id;		/* org.gnome.Calculator */
	char *nom, *resume;	/* dans la langue demandée si le catalogue l'a */
	char *description;	/* paragraphes séparés par une ligne vide, « • » devant un point de liste */
	char *licence, *developpeur;
	char *icone;		/* chemin d'un PNG du catalogue, ou NULL */
	char *bundle;		/* « app/ID/ARCH/BRANCHE » */
	bool telephone;		/* le catalogue dit qu'elle convient au doigt ou à un petit écran */
	int64_t telechargement, installe;	/* octets, 0 : inconnu */
	char *depot;		/* le dépôt Flatpak d'où elle vient (NULL : celui du Store, flathub) */
	bool ajoutee;		/* ajoutée par l'utilisateur, pas encore essayée par ztOS */
};
struct zm_catalogue {
	struct zm_appli *applis;	/* triées par nom, sans casse */
	int n;
	int lues;			/* composants « desktop-application » lus en tout */
};
/* Lit un catalogue AppStream (gzip ou texte). `dossier_icones` : le dossier
 * « icons » rangé à côté (NULL : pas d'icônes). `langue` : « fr », « fr_FR »…
 * (NULL : non traduit). `arch` : celle du téléphone (aarch64). Seules les
 * applis permises par le filtre sont gardées (filtre NULL : toutes).
 * Rend 0 ou un errno (EINVAL : XML illisible). */
int zm_catalogue_lit(struct zm_catalogue *c, const char *chemin, const char *dossier_icones,
		const char *langue, const char *arch, const struct zm_filtre *filtre);
void zm_catalogue_libere(struct zm_catalogue *c);
/* Ajoute à `c` les applis de `autre` (un autre dépôt), en notant leur dépôt
 * `depot` ; une appli déjà dans `c` (même identifiant) garde sa place.
 * `autre` est vidé. `c` reste trié par nom. */
void zm_catalogue_fusionne(struct zm_catalogue *c, struct zm_catalogue *autre, const char *depot);
const struct zm_appli *zm_catalogue_trouve(const struct zm_catalogue *c, const char *id);

/* Recherche, sans casse ni accents, sur le nom, le résumé et l'identifiant ;
 * plusieurs mots : tous. Rend le nombre de résultats (indices dans
 * c->applis, du plus pertinent au moins), `max` au plus. */
int zm_cherche(const struct zm_catalogue *c, const char *texte, int *resultats, int max);

/* ---- installées ---- */
/* Les applis installées pour l'utilisateur sous `dossier_flatpak`
 * (~/.local/share/flatpak) : celles qui ont un « current ». Identifiants
 * triés ; rend leur nombre, *ids à rendre à zm_ids_libere. */
int zm_installees(const char *dossier_flatpak, char ***ids);
void zm_ids_libere(char **ids, int n);
/* Le dossier Flatpak de l'utilisateur : $XDG_DATA_HOME/flatpak, ou
 * ~/.local/share/flatpak. Rend une chaîne à libérer (g_free). */
char *zm_dossier_flatpak(void);
/* Le catalogue et ses icônes, pour un dépôt et une arch :
 * <dossier>/appstream/<depot>/<arch>/active/appstream.xml.gz et …/icons. */
char *zm_chemin_catalogue(const char *dossier_flatpak, const char *depot, const char *arch);
char *zm_chemin_icones(const char *dossier_flatpak, const char *depot, const char *arch);

#endif
