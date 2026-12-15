// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : les travaux, par libflatpak, pour l'utilisateur seulement (Q1) :
// installer, mettre à jour, retirer (et les environnements devenus
// inutiles), rafraîchir le catalogue, chercher les mises à jour. Un fil de
// travail, un travail à la fois, progression et annulation ; jamais dans le
// fil d'interface. Rien ne part seul : chaque travail est demandé par la
// personne (Q4). Étude : docs/etudes/etude-06-logiciels-magasin.md, 7.1.
#ifndef ZM_TRAVAUX_H
#define ZM_TRAVAUX_H

#include <stdbool.h>
#include <stdint.h>

enum zm_quoi { ZM_INSTALLER, ZM_METTRE_A_JOUR, ZM_RETIRER, ZM_CATALOGUE, ZM_CHERCHER_MAJ };

#define ZM_MAJ_MAX 32

struct zm_avance {
	enum zm_quoi quoi;
	char id[256];		/* l'appli du travail ; vide pour le catalogue */
	int pourcent;		/* de l'opération en cours, 0 à 100 */
	int operation, operations;	/* l'opération en cours (1…) et leur nombre */
	char ref[256];		/* ce que l'opération en cours touche */
	unsigned vie;		/* avance quand quelque chose bouge vraiment (octets reçus,
				 * étape) : le garde-fou du réseau le regarde */
	bool fini;
	/* à la fin : 0 ; ECANCELED annulé ; ENOENT introuvable (hors du filtre
	 * compris) ; EEXIST déjà installée ; ENXIO dépôt absent ; ENOSPC
	 * disque plein ; ENETUNREACH pas de réseau ; EBUSY un travail tourne ;
	 * EIO autre (message) */
	int erreur;
	char message[512];	/* le texte de Flatpak, pour les détails */
	/* ZM_CHERCHER_MAJ : les applis qui ont une mise à jour */
	char maj[ZM_MAJ_MAX][256];
	int n_maj;
};

/* `installation` : NULL pour celle de l'utilisateur (~/.local/share/flatpak) ;
 * un dossier pour les tests. */
struct zm_travaux;
struct zm_travaux *zm_travaux_cree(const char *installation);
void zm_travaux_detruit(struct zm_travaux *t);	/* annule le travail en cours et attend */
int zm_travaux_fd(const struct zm_travaux *t);	/* lisible : avance (4 fois par seconde au plus) ou fin */
bool zm_travaux_occupe(const struct zm_travaux *t);
/* Lance un travail. `id` : l'appli (ZM_METTRE_A_JOUR : NULL pour toutes ;
 * ZM_CATALOGUE, ZM_CHERCHER_MAJ : ignoré). `depot` : « flathub ». `donnees` :
 * pour ZM_RETIRER, retirer aussi ~/.var/app/<id>. Faux si un travail tourne
 * ou si l'identifiant est invalide. */
bool zm_travaux_lance(struct zm_travaux *t, enum zm_quoi quoi, const char *id, const char *depot, bool donnees);
void zm_travaux_annule(struct zm_travaux *t);
/* Depuis le fil d'interface : le dernier état du travail. Vrai s'il a changé. */
bool zm_travaux_recolte(struct zm_travaux *t, struct zm_avance *a);

/* Ajoute le dépôt `nom` depuis un fichier .flatpakrepo (celui livré dans
 * l'image : sa clé GPG est dedans, rien n'est téléchargé), avec le filtre
 * `filtre` (chemin d'un fichier, ou NULL). S'il existe déjà, seul son filtre
 * est remis. Synchrone, sans réseau. Rend 0 ou un errno. */
int zm_depot_ajoute(const char *installation, const char *nom, const char *flatpakrepo, const char *filtre);

/* L'architecture de ce système pour Flatpak (« aarch64 » sur le téléphone). */
const char *zm_arch(void);

/* Un identifiant d'appli Flatpak : au moins trois parties séparées par des
 * points, [A-Za-z0-9_-], pas de tiret en tête de partie. */
bool zm_id_valide(const char *id);
/* Retire ~/.var/app/<id> (données de l'appli), sans suivre les liens.
 * Rend 0, ENOENT (rien à retirer) ou un errno. */
int zm_retire_donnees(const char *id);

#endif
