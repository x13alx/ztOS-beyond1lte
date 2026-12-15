// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : ce que l'utilisateur ajoute lui-même, sans nouvelle image (décision
// de x13alx du 2026-12-14, 21 h 30 : « le Store filtre par défaut, il n'enferme
// pas »). Deux listes dans ses données, à côté de la liste du système (dans
// l'image, en lecture seule, jamais modifiée ici) :
//   $XDG_CONFIG_HOME/ztos/magasin/autorisees  un identifiant d'appli par ligne
//   $XDG_CONFIG_HOME/ztos/magasin/depots      « NOM ADRESSE » par ligne
// et le filtre que Flatpak applique au dépôt Flathub, recomposé à partir des
// deux listes : $XDG_DATA_HOME/ztos/magasin/flathub.filtre (le filtre du
// système, puis une règle « allow » par appli ajoutée). Pas de réseau ici.
#ifndef ZM_LISTE_H
#define ZM_LISTE_H

#include <stdbool.h>
#include <stdio.h>

/* Les chemins (à libérer, g_free). */
char *zm_liste_chemin_autorisees(void);
char *zm_liste_chemin_depots(void);
char *zm_liste_chemin_filtre(const char *depot);	/* le filtre recomposé : <depot>.filtre */

/* Les applis ajoutées par l'utilisateur : identifiants valides seulement
 * (zm_id_valide), dans l'ordre du fichier, sans doublon. Rend leur nombre ;
 * *ids à rendre à zm_ids_libere. Fichier absent : 0. */
int zm_liste_autorisees(char ***ids);
bool zm_liste_est_autorisee(const char *id);
/* Rend 0 ; EINVAL (identifiant invalide) ; EEXIST (déjà dans la liste) ;
 * ENOENT (zm_liste_retire : pas dans la liste) ; ou un errno d'écriture.
 * Écriture entière dans un fichier voisin puis renommage. */
int zm_liste_autorise(const char *id);
int zm_liste_retire(const char *id);

/* Les dépôts ajoutés par l'utilisateur. */
struct zm_depot_u {
	char nom[64];
	char adresse[1024];
};
/* Un nom de dépôt : [a-z0-9][a-z0-9_-]*, 63 caractères au plus, jamais
 * « flathub » (celui du système). */
bool zm_depot_nom_valide(const char *nom);
/* Une adresse : un fichier .flatpakrepo, en https:// ou un chemin absolu.
 * Seul ce format porte la clé du dépôt : la vérification des signatures
 * n'est jamais coupée. */
bool zm_depot_adresse_valide(const char *adresse);
int zm_liste_depots(struct zm_depot_u **d);	/* rend leur nombre ; free(*d) */
int zm_liste_depot_ajoute(const char *nom, const char *adresse);	/* 0, EINVAL, EEXIST, errno */
int zm_liste_depot_retire(const char *nom);				/* 0, EINVAL, ENOENT, errno */

/* Recompose le filtre : le texte du filtre du système (`systeme`), puis pour
 * chaque appli ajoutée « allow app/ID » et « allow runtime/ID.* » (ses
 * extensions : langues, débogage). Le résultat est relu par zm_filtre_lit
 * avant d'être mis en place (un filtre que Flatpak refuserait ne l'est jamais).
 * Rend 0, ENOENT (filtre du système absent), EINVAL, ou un errno. */
int zm_liste_compose_filtre(const char *systeme, const char *sortie);

/* Les applis qu'un filtre permet nommément (« allow app/ID », sans joker) :
 * pour « ztstore liste ». Rend leur nombre ; *ids à rendre à zm_ids_libere. */
int zm_filtre_applis(const char *chemin, char ***ids);

#endif
