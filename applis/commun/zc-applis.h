// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : « ouvrir avec… ». Les applis capables d'ouvrir un
 * type de fichier, d'après leurs fichiers .desktop (MimeType) et les
 * fichiers mimeapps.list (associations ajoutées, retirées, choix par défaut),
 * le choix par défaut retenu, et le lancement d'une appli sur un fichier.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14
 * (shell 22, pour Fichiers ; pièce commune annoncée au shell 6).
 *
 * Normes suivies (freedesktop.org) : Desktop Entry 1.5 (clés Type, Name,
 * Name[lang], Exec et ses codes, Icon, MimeType, Hidden, NoDisplay,
 * identifiant d'un fichier rangé dans un sous-dossier : « kde4-x.desktop ») ;
 * MIME Applications Associations 1.0.1 (fichiers et ordre de recherche,
 * sections [Default Applications], [Added Associations], [Removed
 * Associations]). Ni GIO, ni base MIME : le type vient de zc-types.
 * Aucune dépendance au cœur ni à cairo. Rien n'est lancé par un shell.
 */
#ifndef ZC_APPLIS_H
#define ZC_APPLIS_H

#include <stdbool.h>
#include <stddef.h>

struct zc_appli {
	char id[256];		/* identifiant : « org.gnome.TextEditor.desktop » */
	char nom[128];		/* Name dans la langue des Paramètres, sinon Name */
	char exec[512];		/* la ligne Exec telle quelle */
	char icone[256];
	bool defaut;		/* le choix par défaut pour ce type */
	bool notre;		/* une appli de ztOS (identifiant « zt… ») */
};

/* Le type MIME de `chemin` : « inode/directory » pour un dossier, celui de
 * zc-types d'après l'extension, sinon « application/octet-stream ». */
const char *zc_mime_de(const char *chemin, char *sortie, size_t n);

/* Les applis pour `mime`, le choix par défaut d'abord, puis les nôtres, puis
 * les autres par nom. Une association de MimeType « image/<tout> » vaut pour
 * tout « image/… ». Rend le nombre (0 : aucune) ; *liste à libérer par free. */
int zc_applis_pour(const char *mime, struct zc_appli **liste);

/* « Toujours utiliser » : écrit `mime=id` dans [Default Applications] de
 * $XDG_CONFIG_HOME/mimeapps.list (le reste du fichier est gardé), d'un bloc. */
bool zc_appli_retenir(const char *mime, const char *id);

/* Lance l'appli sur `chemin` (absolu), détachée, sans shell, et note le
 * fichier dans le journal des récents. Faux si rien n'a pu être lancé. */
bool zc_ouvrir_avec(const char *chemin, const struct zc_appli *a);

/* La ligne Exec découpée comme la norme le dit (guillemets, échappements,
 * codes %f %F %u %U %i %c %k %%), le fichier mis à la place de son code,
 * ou ajouté à la fin s'il n'y en a pas. Les morceaux sont écrits dans
 * `tampon` ; argv finit par NULL. Rend le nombre d'arguments, -1 si la
 * ligne est invalide (guillemet non fermé, code inconnu dans un mot). */
int zc_exec_argv(const char *exec, const char *chemin, const char *icone, const char *nom,
		char **argv, int max, char *tampon, size_t taille);

#endif
