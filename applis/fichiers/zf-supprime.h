// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : suppression définitive d'un arbre, et le chemin de la corbeille
// XDG (lecture seule : la corbeille elle-même est zc-corbeille, shell 3).
#ifndef ZF_SUPPRIME_H
#define ZF_SUPPRIME_H

#include <stdbool.h>
#include <stddef.h>

/* Le dossier de la corbeille : $XDG_DATA_HOME/Trash, à défaut
 * ~/.local/share/Trash (le même que zc-corbeille). Rien n'est créé. */
bool zf_dossier_corbeille(char *sortie, size_t taille);

/* Supprime définitivement un fichier ou un arbre, sans suivre les liens ni
 * quitter son système de fichiers. Rend 0 ou le premier errno rencontré
 * (le parcours continue : ce qui peut l'être est supprimé). `annule`, s'il
 * n'est pas NULL, est lu entre deux éléments : vrai arrête et rend ECANCELED. */
int zf_supprime_arbre(const char *chemin, const _Atomic bool *annule);

#endif
