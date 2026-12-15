// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : chemins. Dossier personnel et dossiers XDG, jointure, parent,
// nom, « est sous », création de dossiers, écriture atomique d'un petit
// fichier. Aucune dépendance hors de la libc.
#ifndef ZF_CHEMIN_H
#define ZF_CHEMIN_H

#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

#define ZF_CHEMIN_MAX 4096

/* Le dossier personnel ($HOME), sans barre finale ; "" s'il est inconnu. */
const char *zf_maison(void);
/* $XDG_DATA_HOME ou ~/.local/share ; $XDG_CONFIG_HOME ou ~/.config.
 * Faux si le résultat ne tient pas ou si le dossier personnel est inconnu. */
bool zf_dossier_donnees(char *sortie, size_t taille);
bool zf_dossier_reglages(char *sortie, size_t taille);

/* `base`/`nom` ; une seule barre entre les deux, y compris pour "/". */
bool zf_joint(char *sortie, size_t taille, const char *base, const char *nom);
/* Le dossier parent de `chemin` ("/" pour ce qui est à la racine, et pour "/"). */
bool zf_parent(char *sortie, size_t taille, const char *chemin);
/* Le dernier élément de `chemin` : pointe dans `chemin`. */
const char *zf_nom(const char *chemin);
/* Vrai si `chemin` est `racine` ou quelque chose dessous (comparaison de
 * texte, élément par élément : « /a/bc » n'est pas sous « /a/b »). */
bool zf_est_sous(const char *chemin, const char *racine);

/* Crée le dossier et ses parents manquants. Rend 0 ou un errno. */
int zf_cree_dossiers(const char *chemin, mode_t mode);

/* Écrit `contenu` dans `chemin` par un fichier temporaire du même dossier
 * puis rename : jamais de fichier à moitié écrit. Rend 0 ou un errno. */
int zf_ecrit_atomique(const char *chemin, const char *contenu, size_t longueur, mode_t mode);

/* Lit un petit fichier en entier (1 Mio au plus). Rend un tampon terminé par
 * 0 à libérer par free, ou NULL. */
char *zf_lit_fichier(const char *chemin, size_t *longueur);


/* Les dossiers de l'utilisateur, d'après ~/.config/user-dirs.dirs. `cle` :
 * DESKTOP, DOWNLOAD, TEMPLATES, PUBLICSHARE, DOCUMENTS, MUSIC, PICTURES,
 * VIDEOS. Sans ce fichier (ou sans la ligne), le nom anglais d'usage sous le
 * dossier personnel. Le dossier peut ne pas exister. */
bool zf_dossier_xdg(const char *cle, char *sortie, size_t taille);
int zf_xdg_nombre(void);
const char *zf_xdg_cle(int i);

/* Vrai pour ce qu'on ne supprime, ne déplace ni ne renomme jamais : la
 * racine, le dossier personnel, ce qui le contient, les dossiers XDG. */
bool zf_protege(const char *chemin);
/* Vrai sous /dev, /proc et /sys, liens symboliques résolus : affichés, mais
 * aucune opération n'y est proposée et rien ne s'y ouvre (règles 2 et 12 du
 * projet : jamais d'écriture vers un périphérique). */
bool zf_pseudo_systeme(const char *chemin);

#endif
