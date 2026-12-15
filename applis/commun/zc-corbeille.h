// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la corbeille, une seule pour Fichiers et Galerie
 * (décision de x13alx du 2026-12-14), à la norme XDG :
 * ~/.local/share/Trash/files et ~/.local/share/Trash/info/<nom>.trashinfo.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Version 1.1 (2026-12-14, demande du shell 25) : zc_corbeille_restaurer_vers.
 * Version 1.2 (demandes du shell 22) : zc_corbeille_accepte,
 * zc_corbeille_purger_a.
 *
 * Version 1 : la corbeille du dossier personnel seulement (même système de
 * fichiers : un rename, jamais de copie). Un fichier d'un autre volume est
 * refusé (ZC_CORBEILLE_AUTRE_VOLUME) : à l'appli de proposer la suppression
 * définitive. Cette pièce ne dépend ni du cœur ni de cairo.
 */
#ifndef ZC_CORBEILLE_H
#define ZC_CORBEILLE_H

#include <stdbool.h>
#include <stdint.h>

enum zc_corbeille_code {
	ZC_CORBEILLE_OK,
	ZC_CORBEILLE_ABSENT,		/* le fichier n'existe pas (ou plus) */
	ZC_CORBEILLE_AUTRE_VOLUME,
	ZC_CORBEILLE_PRIS,		/* restaurer : un fichier porte déjà ce nom à l'origine */
	ZC_CORBEILLE_ECHEC,		/* autre erreur (errno gardé) */
};

struct zc_jete {
	char nom[256];		/* le nom dans Trash/files (identifiant dans la corbeille) */
	char origine[4096];	/* chemin d'origine, absolu */
	int64_t jete_le;	/* secondes Unix */
	int64_t taille;		/* octets ; un dossier : son contenu */
	bool dossier;
};

/* Vrai si `chemin` peut aller à la corbeille (même volume qu'elle, ni elle
 * ni un dossier qui la contient), pour le dire avant de le proposer (sinon :
 * « suppression définitive »). Crée la corbeille (0700) au besoin. */
bool zc_corbeille_accepte(const char *chemin);
/* Met un fichier ou un dossier à la corbeille. `nom` (256 octets, ou NULL)
 * reçoit son nom dans la corbeille : un nom de plus de 200 octets y est
 * raccourci (le nom entier revient à la restauration ; version 1.3). */
enum zc_corbeille_code zc_corbeille_jeter(const char *chemin, char *nom);
/* Le contenu, du plus récent au plus ancien, dans un tableau à libérer par
 * free ; rend le nombre d'entrées (0 : vide, *liste NULL). */
int zc_corbeille_lister(struct zc_jete **liste);
/* Remet à sa place d'origine (dossiers parents recréés). Ne remplace jamais
 * un fichier existant. */
enum zc_corbeille_code zc_corbeille_restaurer(const char *nom);
/* La même chose vers un autre chemin absolu (le nom d'origine est repris :
 * « photo (2).jpg »). Parents recréés ; ne remplace jamais rien
 * (ZC_CORBEILLE_PRIS) ; un chemin relatif est refusé (ZC_CORBEILLE_ECHEC). */
enum zc_corbeille_code zc_corbeille_restaurer_vers(const char *nom, const char *chemin);
/* Supprime pour de bon une entrée ; NULL : toute la corbeille. */
enum zc_corbeille_code zc_corbeille_supprimer(const char *nom);
/* Supprime ce qui a été jeté il y a plus de `jours` jours (30) ; rend
 * combien d'entrées sont parties. */
int zc_corbeille_purger(int jours);
/* La même chose à l'heure `maintenant` (secondes Unix), pour les essais. */
int zc_corbeille_purger_a(int jours, int64_t maintenant);

#endif
