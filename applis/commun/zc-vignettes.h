// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le cache de vignettes. Le cœur ne décode aucune
 * image : cette pièce décode (gdk-pixbuf) sur le fil de travail, réduit,
 * garde sur disque (~/.cache/ztos/<appli>/vignettes/) et en mémoire.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZC_VIGNETTES_H
#define ZC_VIGNETTES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <cairo.h>

/* cote_px : côté des vignettes gardées, en pixels (carrées, rognées au
 * centre) ; en_memoire : combien de vignettes décodées au plus. Demande
 * zc_init et zc_travail_init. `prete` (ou NULL) est appelée sur le fil de la
 * boucle quand une vignette demandée vient d'arriver : y augmenter la
 * révision de sa liste et appeler zmc_redraw. */
void zc_vignettes_init(int cote_px, int en_memoire, void (*prete)(const char *chemin));
/* La vignette de ce fichier, ou NULL si elle n'est pas encore là : elle est
 * alors demandée au fil de travail (une seule fois). `modifie_le` (secondes
 * Unix du fichier) périme une vignette plus ancienne. La surface appartient
 * au cache : ne pas la détruire, ne pas la garder après le dessin. */
cairo_surface_t *zc_vignette(const char *chemin, int64_t modifie_le);
/* Oublier ce qui est demandé et pas encore fait (on a quitté la page). */
void zc_vignettes_oublier(void);
/* Retirer un fichier du cache, disque compris (photo supprimée ou modifiée). */
void zc_vignette_retirer(const char *chemin);

/* ---- par clé (version 1.1, repris de zc-vignettes-cles.h du shell 6) ----
 * Un média désigné par une clé (son identifiant dans une base), pas par un
 * chemin : le chemin est demandé à l'appli sur le fil de travail. */
/* `chemin` tourne sur le fil de travail : il écrit le chemin absolu du
 * fichier de la clé (là où il est, corbeille comprise) et rend vrai, ou rend
 * faux (pas d'image : une vidéo, un fichier disparu). `pretes` (ou NULL)
 * tourne sur le fil de la boucle à chaque arrivée. `budget` : octets de
 * vignettes décodées gardés en mémoire (0 : 64 Mo). Demande zc_init et
 * zc_travail_init. */
void zc_vignettes_cles_init(bool (*chemin)(uint64_t cle, char *sortie, size_t n),
                            void (*pretes)(uint64_t cle), size_t budget);
/* La vignette de la clé au côté voulu (en pixels), ou NULL si elle n'est
 * pas encore là (elle est alors demandée). Rend une RÉFÉRENCE : à rendre par
 * cairo_surface_destroy après le dessin. Utilisable depuis le fil du cœur
 * qui dessine les lignes d'avance. */
cairo_surface_t *zc_vignette_cle(uint64_t cle, int cote_px, int64_t version);
/* Retirer une clé, toutes tailles, mémoire et disque (média supprimé). */
void zc_vignette_cle_retirer(uint64_t cle);
/* Oublier les échecs (après un balayage : un fichier a pu devenir lisible). */
void zc_vignettes_echecs_oublier(void);

/* Un décodeur facultatif pour les clés (version 1.2, demande du shell 25 par
 * le shell 6) : il tourne sur le fil de travail, AVANT gdk-pixbuf, et rend
 * une image de taille quelconque (une vidéo : une image qu'il en tire), dont
 * la pièce prend le carré du milieu, réduit à `cote`, et qu'elle garde sur
 * disque comme les autres ; ou NULL, et gdk-pixbuf est essayé sur le chemin.
 * La surface rendue est détruite par la pièce. (Même garde que dans
 * zc-vignettes-cles.h : l'un, l'autre ou les deux.) */
#ifndef ZC_VIGNETTES_DECODEUR
#define ZC_VIGNETTES_DECODEUR
void zc_vignettes_decodeur(cairo_surface_t *(*decodeur)(uint64_t cle, int cote));
#endif

#endif
