// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : les opérations. Renommage et nouveau dossier (immédiats), et
// la file des opérations longues (copie, duplication, déplacement,
// suppression, mise à la corbeille) sur un fil de travail unique, avec
// progression, annulation et conflits. Rien ne tourne dans le fil
// d'interface. Aucune dépendance au cœur.
#ifndef ZF_OPS_H
#define ZF_OPS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* ---- immédiat ---- */

/* 0 si `nom` peut nommer un fichier : ni vide, ni « . » ni « .. », sans
 * barre, 255 octets au plus. Sinon EINVAL ou ENAMETOOLONG. */
int zf_nom_valide(const char *nom);
/* Renomme sur place. Rend 0, EEXIST si le nom est pris (rien n'est écrasé),
 * EPERM pour un dossier protégé, ou l'errno du système. */
int zf_renomme(const char *chemin, const char *nouveau_nom);
/* Crée `dans`/`nom`, ou « nom (2) », « nom (3) »… si le nom est pris.
 * `nom_donne` reçoit le nom pris. Rend 0 ou un errno. */
int zf_nouveau_dossier(const char *dans, const char *nom, char *nom_donne, size_t taille);

/* ---- la file ---- */

enum zf_op {
	ZF_OP_COPIE,		/* vers un dossier d'arrivée */
	ZF_OP_DUPLIQUE,		/* sur place, sous « nom (2).ext » */
	ZF_OP_DEPLACE,		/* vers un dossier d'arrivée */
	ZF_OP_CORBEILLE,	/* corbeille XDG */
	ZF_OP_SUPPRIME,		/* définitif : à n'envoyer qu'après confirmation */
};

enum zf_conflit {
	ZF_C_DEMANDE,		/* pas encore répondu */
	ZF_C_REMPLACE,
	ZF_C_GARDE_LES_DEUX,
	ZF_C_PASSE,
};

/* Bilan d'une opération finie. */
struct zf_bilan {
	enum zf_op op;
	int elements;		/* éléments demandés */
	int faits;		/* menés au bout */
	int passes;		/* laissés sur un conflit */
	int erreurs;
	int premier_errno;	/* la première erreur, et sur quoi */
	char premier_chemin[512];
	bool annulee;
};

/* Ce que l'interface montre. */
struct zf_avance {
	bool active;		/* une opération tourne */
	enum zf_op op;
	int element, elements;	/* « copie 3 sur 12 » */
	int pour_cent;		/* 0 à 100 */
	int en_attente;		/* opérations derrière celle-ci */
	/* un conflit attend une réponse (zf_ops_repond) */
	bool conflit;
	char conflit_nom[256];
	/* nombre d'opérations finies depuis la création, et la dernière */
	unsigned finies;
	struct zf_bilan dernier;
};

struct zf_ops;
struct zf_ops *zf_ops_cree(void);
/* Annule ce qui tourne, jette ce qui attend, arrête le fil. */
void zf_ops_detruit(struct zf_ops *o);
/* Lisible quand l'état a changé : à donner à zmc_watch_fd. Le fil de travail
 * le signale au plus quatre fois par seconde, et seulement quand le
 * pourcentage change ; jamais au repos. */
int zf_ops_fd(const struct zf_ops *o);

/* Met une opération dans la file. `sources` : chemins absolus (copiés).
 * `arrivee` : dossier d'arrivée pour copie et déplacement, NULL sinon.
 * Rend 0, ou un errno si la demande est refusée d'emblée (EINVAL). */
int zf_ops_lance(struct zf_ops *o, enum zf_op op, const char *const *sources, int n, const char *arrivee);
/* Annule l'opération en cours : le fichier en cours de copie (temporaire)
 * est retiré, ce qui est déjà fait reste. La file continue. */
void zf_ops_annule(struct zf_ops *o);
/* Réponse à un conflit ; `pour_la_suite` : même réponse pour le reste de
 * cette opération. */
void zf_ops_repond(struct zf_ops *o, enum zf_conflit choix, bool pour_la_suite);
/* Vide le descripteur et copie l'état. */
void zf_ops_etat(struct zf_ops *o, struct zf_avance *a);

#endif
