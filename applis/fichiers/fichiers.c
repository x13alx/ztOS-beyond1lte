// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : l'appli. Les actions, les rappels du cœur, les descripteurs
// suivis par la boucle (lecture, veille, recherche, opérations, mesure,
// instance unique). Le dessin est dans vue.c ; le modèle, dans zf-*.c.
// Rien ne tourne au repos : pas de minuterie, sauf l'échéance unique de la
// recherche (300 ms après la dernière frappe).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "fichiers.h"
#include "zc-ouvrir.h"
#include "zc-util.h"

#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

struct fichiers fi;

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

/* ---- lignes des pages de liste ---- */

void fi_lignes_vide(void) {
	for (int i = 0; i < fi.n_lignes; i++) free(fi.lignes[i].chemin);
	fi.n_lignes = 0;
	fi.revision++;
}

void fi_ligne_ajoute(const char *chemin, bool dossier, int64_t taille, const char *detail, bool manque) {
	if (fi.n_lignes == fi.cap_lignes) {
		int cap = fi.cap_lignes ? fi.cap_lignes * 2 : 64;
		struct fi_ligne *plus = realloc(fi.lignes, (size_t)cap * sizeof(*plus));
		if (!plus) return;
		fi.lignes = plus;
		fi.cap_lignes = cap;
	}
	struct fi_ligne *l = &fi.lignes[fi.n_lignes];
	memset(l, 0, sizeof(*l));
	l->chemin = strdup(chemin);
	if (!l->chemin) return;
	l->nom = zf_nom(l->chemin);
	if (!*l->nom) l->nom = l->chemin;	/* « / » */
	l->dossier = dossier;
	l->taille = taille;
	l->manque = manque;
	l->attenue = manque || l->nom[0] == '.';
	snprintf(l->detail, sizeof(l->detail), "%s", detail ? detail : "");
	fi.n_lignes++;
	fi.revision++;
}

void fi_chemin_court(char *sortie, size_t taille, const char *chemin) {
	const char *maison = zf_maison();
	size_t n = strlen(maison);
	if (n > 1 && !strncmp(chemin, maison, n) && (chemin[n] == '/' || !chemin[n]))
		snprintf(sortie, taille, "~%s", chemin + n);
	else snprintf(sortie, taille, "%s", chemin);
}

const char *fi_titre_page(int page) {
	switch (page) {
	case P_FAVORIS: return "favourites";
	case P_RECENTS: return "recent";
	case P_EXPLORER: return "explorer";
	case P_RECHERCHE: return "search";
	case P_RACINE: return "root";
	case P_CORBEILLE: return "trash";
	case P_PROPRIETES: return "properties";
	case P_CHOIX: return fi.choix_op == ZF_OP_DEPLACE ? "move to" : "copy to";
	case P_RENOMMER: return "rename";
	case P_OUVRIR_AVEC: return "open with";
	}
	return "";
}

/* « 12 Ko · il y a 3 jours » */
static void detail_fichier(char *sortie, size_t taille, int64_t octets, int64_t quand) {
	char t[48] = "", d[64] = "";
	zc_taille_lisible(t, sizeof(t), (uint64_t)(octets > 0 ? octets : 0));
	if (quand > 0) zc_date_relative(d, sizeof(d), (time_t)quand, time(NULL));
	snprintf(sortie, taille, "%s%s%s", t, d[0] ? " · " : "", d);
}

/* ---- dossiers ---- */

static int rang_dossier(void) {
	return fi.v.page == ZF_RACINE ? 1 : 0;
}

const struct zf_dossier *fi_dossier(void) {
	return zf_dossier_affiche(&fi.v) ? &fi.dossier[rang_dossier()] : NULL;
}

/* Le dossier de l'onglet actif est-il celui qu'il faut montrer ? Sinon, le lire. */
static void charge_dossier(bool force) {
	const char *chemin = zf_dossier_affiche(&fi.v);
	if (!chemin) return;
	int k = rang_dossier();
	struct zf_dossier *d = &fi.dossier[k];
	bool meme = d->chemin && !strcmp(d->chemin, chemin);
	if (!force && meme && !zf_dossier_a_change(d) && d->etat != ZF_ABSENT) {
		/* la veille suit-elle bien ce dossier ? */
		if (fi.veille_de != k) {
			zf_veille_pose(&fi.veille, chemin);
			fi.veille_de = k;
		}
		return;
	}
	zmc_list_lock(true);
	zf_chargeur_demande(fi.chargeur, d, chemin);
	zmc_list_lock(false);
	zf_veille_pose(&fi.veille, chemin);
	fi.veille_de = k;
	fi.revision++;
}

static void sur_chargeur(int fd, void *data) {
	(void)fd; (void)data;
	int k = fi.veille_de >= 0 ? fi.veille_de : rang_dossier();
	zmc_list_lock(true);
	bool change = zf_chargeur_recolte(fi.chargeur, &fi.dossier[k]);
	zmc_list_lock(false);
	if (change) {
		fi.revision++;
		zmc_redraw();
	}
}

static void sur_veille(int fd, void *data) {
	(void)fd; (void)data;
	if (fi.veille_de < 0) return;
	struct zf_dossier *d = &fi.dossier[fi.veille_de];
	zmc_list_lock(true);
	enum zf_veille_effet effet = zf_veille_traite(&fi.veille, d);
	zmc_list_lock(false);
	switch (effet) {
	case ZF_V_RIEN: return;
	case ZF_V_CHANGE: break;
	case ZF_V_RELIRE: charge_dossier(true); break;
	case ZF_V_DISPARU:
		/* le dossier montré a disparu : on remonte jusqu'à ce qui existe */
		while (zf_dossier_affiche(&fi.v) && zf_monte(&fi.v)) {
			struct stat st;
			if (stat(zf_dossier_affiche(&fi.v), &st) == 0) break;
		}
		charge_dossier(true);
		break;
	}
	fi.revision++;
	zmc_redraw();
}

/* ---- les pages de liste ---- */

static void remplit_favoris(void) {
	fi_lignes_vide();
	for (int i = 0; i < fi.favoris.n; i++) {
		const char *c = fi.favoris.chemins[i];
		struct stat st;
		bool la = stat(c, &st) == 0;
		char court[ZF_CHEMIN_MAX];
		fi_chemin_court(court, sizeof(court), c);
		fi_ligne_ajoute(c, la && S_ISDIR(st.st_mode), la ? st.st_size : 0, court, !la);
	}
}

static void remplit_recents(void) {
	fi_lignes_vide();
	struct zf_recent *r;
	int n = zf_recents_liste(&r, (int64_t)time(NULL) - 7 * 24 * 3600);	/* ces 7 derniers jours */
	for (int i = 0; i < n; i++) {
		struct stat st;
		if (lstat(r[i].chemin, &st) < 0) continue;
		char d[160];
		detail_fichier(d, sizeof(d), S_ISREG(st.st_mode) ? st.st_size : 0, r[i].ouvert_le);
		fi_ligne_ajoute(r[i].chemin, S_ISDIR(st.st_mode), st.st_size, d, false);
	}
	zf_recents_libere(r, n);
}

static void remplit_recherche(void) {
	fi_lignes_vide();
	for (int i = 0; i < fi.res.n; i++) {
		char parent[ZF_CHEMIN_MAX], court[ZF_CHEMIN_MAX];
		if (!zf_parent(parent, sizeof(parent), fi.res.t[i].chemin)) snprintf(parent, sizeof(parent), "/");
		fi_chemin_court(court, sizeof(court), parent);
		fi_ligne_ajoute(fi.res.t[i].chemin, fi.res.t[i].dossier, fi.res.t[i].taille, court, false);
	}
}

static void remplit_corbeille(void) {
	zc_corbeille_vue_charger(&fi.corb);
	fi.revision++;
}

static void remplit_choix(void) {
	fi_lignes_vide();
	zmc_list_lock(true);
	zf_dossier_lis(&fi.choix_d, fi.choix);
	zmc_list_lock(false);
	for (int i = 0; i < fi.choix_d.n_montrees; i++) {
		const struct zf_entree *e = zf_dossier_ligne(&fi.choix_d, i);
		if (e->genre != ZF_DOSSIER) continue;	/* des dossiers seulement */
		char chemin[ZF_CHEMIN_MAX];
		if (!zf_dossier_chemin(&fi.choix_d, e, chemin, sizeof(chemin))) continue;
		fi_ligne_ajoute(chemin, true, 0, "", false);
	}
}

/* `page` : celle qui arrive (zmc.page ne change qu'à la fin du glissement). */
static void recharge(int page) {
	zmc_list_lock(true);
	switch (page) {
	case P_FAVORIS: remplit_favoris(); break;
	case P_RECENTS: remplit_recents(); break;
	case P_RECHERCHE: remplit_recherche(); break;
	case P_CORBEILLE: remplit_corbeille(); break;
	case P_CHOIX: zmc_list_lock(false); remplit_choix(); zmc_list_lock(true); break;
	default: break;
	}
	zmc_list_lock(false);
	if (page == P_EXPLORER || page == P_RACINE) charge_dossier(false);
}

void fi_recharge(void) {
	recharge(zmc.page);
}

void fi_ouvre_page(int page, int dir) {
	if (page < ZF_N_PAGES) {
		if (!zf_va_page(&fi.v, (enum zf_page)page)) return;
	}
	fi.message[0] = 0;
	fi.menu = M_AUCUN;
	if (fi.saisie_active && page != P_RECHERCHE && page != P_RENOMMER) {
		fi.saisie_active = false;
		zmc_keyboard(false);
	}
	if (zmc.page != page) zmc_go(page, dir);
	recharge(page);
	zmc_redraw();
}

/* ---- recherche ---- */

static void sur_recherche(int fd, void *data) {
	(void)fd; (void)data;
	if (zf_recherche_recolte(fi.recherche, &fi.res) && zmc.page == P_RECHERCHE) {
		zmc_list_lock(true);
		remplit_recherche();
		zmc_list_lock(false);
		zmc_redraw();
	}
}

static void lance_recherche(void) {
	zmc_every(0, NULL);	/* l'échéance unique est tombée : coupée */
	zf_recherche_lance(fi.recherche, &fi.res, zf_maison(), fi.mots, fi.dossier[0].montre_caches);
	zmc_list_lock(true);
	remplit_recherche();
	zmc_list_lock(false);
	zmc_redraw();
}

/* ---- opérations ---- */

static void sur_ops(int fd, void *data) {
	(void)fd; (void)data;
	zf_ops_etat(fi.ops, &fi.avance);
	if (fi.avance.conflit && fi.menu != M_CONFLIT) {
		fi.menu = M_CONFLIT;
		fi.conflit_suite = false;
	}
	if (fi.avance.finies != fi.finies_vues) {
		fi.finies_vues = fi.avance.finies;
		const struct zf_bilan *b = &fi.avance.dernier;
		if (b->annulee) snprintf(fi.message, sizeof(fi.message), "%s", ZT_("stopped: what was done stays"));
		else if (b->erreurs) snprintf(fi.message, sizeof(fi.message), ZT_("%d could not be done"), b->erreurs);
		else if (b->passes) snprintf(fi.message, sizeof(fi.message), ZT_("%d skipped"), b->passes);
		else fi.message[0] = 0;
		zmc_list_lock(true);
		zf_coches_verifie(&fi.v);
		zmc_list_lock(false);
		if (zmc.page == P_CORBEILLE || zmc.page == P_RECENTS || zmc.page == P_FAVORIS) fi_recharge();
	}
	fi.revision++;
	zmc_redraw();
}

/* Les chemins cochés, pour zf_ops_lance. */
static const char **sources(int *n) {
	*n = fi.v.n_coches;
	const char **s = malloc(sizeof(*s) * (size_t)(*n > 0 ? *n : 1));
	for (int i = 0; s && i < *n; i++) s[i] = fi.v.coches[i].chemin;
	return s;
}

static void lance_op(enum zf_op op, const char *arrivee) {
	int n;
	const char **s = sources(&n);
	if (s && n > 0 && zf_ops_lance(fi.ops, op, s, n, arrivee) == 0) {
		zmc_list_lock(true);
		zf_selection_sort(&fi.v);
		zmc_list_lock(false);
	}
	free(s);
	zf_ops_etat(fi.ops, &fi.avance);
}

/* ---- mesure (propriétés) ---- */

static void sur_mesure(int fd, void *data) {
	(void)fd; (void)data;
	if (zf_mesure_recolte(fi.mesure, &fi.mesure_r) && zmc.page == P_PROPRIETES) zmc_redraw();
}

static void ouvre_proprietes(const char *chemin) {
	snprintf(fi.proprietes, sizeof(fi.proprietes), "%s", chemin);
	memset(&fi.mesure_r, 0, sizeof(fi.mesure_r));
	zf_mesure_lance(fi.mesure, chemin);
	fi_ouvre_page(P_PROPRIETES, 1);
}

/* ---- instance unique ---- */

static void sur_instance(int fd, void *data) {
	(void)data;
	char recu[ZF_CHEMIN_MAX], chemin[PATH_MAX];
	if (!zf_instance_lit(fd, recu, sizeof(recu)) || !recu[0]) return;
	/* revue du shell 24 (défaut 4) : le chemin réel, sans lien ni « .. » */
	if (!realpath(recu, chemin)) return;
	struct stat st;
	if (stat(chemin, &st) < 0 || !S_ISDIR(st.st_mode)) return;
	fi.v.page = ZF_EXPLORER;
	zf_ouvre_dossier(&fi.v, chemin);
	fi_ouvre_page(P_EXPLORER, 1);
}

/* ---- toucher ---- */

static void ouvre_fichier(const char *chemin) {
	/* jamais sous /dev, /proc, /sys ; jamais d'exécution : l'appli du type */
	if (zf_pseudo_systeme(chemin)) return;
	/* zc_ouvrir (shell 3) : le choix « toujours » de la personne d'abord,
	 * puis nos applis par famille, sinon xdg-open */
	if (!zc_ouvrir(chemin)) snprintf(fi.message, sizeof(fi.message), "%s", ZT_("no app opens this file"));
}

static void ouvre_ligne(const char *chemin, bool dossier) {
	if (dossier) {
		if (zmc.page != P_EXPLORER && zmc.page != P_RACINE) fi.v.page = ZF_EXPLORER;
		zf_ouvre_dossier(&fi.v, chemin);
		fi_ouvre_page(fi.v.page, 1);
		return;
	}
	ouvre_fichier(chemin);
}

/* L'entrée `rang` du dossier affiché : son chemin. */
static bool chemin_entree(int rang, char *chemin, size_t taille, const struct zf_entree **e) {
	const struct zf_dossier *d = fi_dossier();
	if (!d || rang < 0 || rang >= d->n_montrees) return false;
	*e = zf_dossier_ligne(d, rang);
	return zf_dossier_chemin(d, *e, chemin, taille);
}

static void coche_entree(int rang) {
	char chemin[ZF_CHEMIN_MAX];
	const struct zf_entree *e;
	if (!chemin_entree(rang, chemin, sizeof(chemin), &e)) return;
	if (zf_pseudo_systeme(chemin)) return;
	zmc_list_lock(true);
	zf_coche_bascule(&fi.v, chemin, e->taille, e->genre == ZF_DOSSIER);
	zmc_list_lock(false);
	fi.revision++;
}

static void touche_ligne(int rang) {
	if (zmc.page == P_EXPLORER || zmc.page == P_RACINE) {
		char chemin[ZF_CHEMIN_MAX];
		const struct zf_entree *e;
		if (!chemin_entree(rang, chemin, sizeof(chemin), &e)) return;
		if (fi.v.selection) coche_entree(rang);
		else ouvre_ligne(chemin, e->genre == ZF_DOSSIER);
		return;
	}
	if (rang < 0 || rang >= fi.n_lignes) return;
	struct fi_ligne *l = &fi.lignes[rang];
	switch (zmc.page) {
	case P_FAVORIS:
		if (l->manque) {	/* un favori disparu : un toucher le retire */
			zf_favoris_retire(&fi.favoris, l->chemin);
			fi_recharge();
		} else ouvre_ligne(l->chemin, l->dossier);
		break;
	case P_RECENTS:
	case P_RECHERCHE:
		if (fi.v.selection) {
			zmc_list_lock(true);
			zf_coche_bascule(&fi.v, l->chemin, l->taille, l->dossier);
			zmc_list_lock(false);
			fi.revision++;
		} else ouvre_ligne(l->chemin, l->dossier);
		break;
	case P_CHOIX:
		snprintf(fi.choix, sizeof(fi.choix), "%s", l->chemin);
		fi_recharge();
		break;
	}
}

int fi_menu_plus(enum zf_menu s[ZF_MENU_MAX]) {
	enum zf_menu tout[ZF_MENU_MAX];
	int n = zf_menu(&fi.v, tout), k = 0;
	for (int i = 0; i < n; i++) s[k++] = tout[i];
	return k;
}

static void applique_tri(int tri) {
	zmc_list_lock(true);
	for (int k = 0; k < 2; k++) {
		if (tri == 4) fi.dossier[k].decroissant = !fi.dossier[k].decroissant;
		else fi.dossier[k].tri = (enum zf_tri)tri;
		zf_dossier_trie(&fi.dossier[k]);
	}
	zmc_list_lock(false);
	fi.revision++;
}

static void ligne_de_menu(int i) {
	enum fi_menu m = fi.menu;
	fi.menu = M_AUCUN;
	switch (m) {
	case M_PLUS: {
		enum zf_menu s[ZF_MENU_MAX];
		int n = fi_menu_plus(s);
		if (i < 0 || i >= n) return;
		switch (s[i]) {
		case ZF_M_TRIER: fi.menu = M_TRI; break;
		case ZF_M_CACHES:
			zmc_list_lock(true);
			for (int k = 0; k < 2; k++) {
				fi.dossier[k].montre_caches = !fi.dossier[k].montre_caches;
				zf_dossier_trie(&fi.dossier[k]);
			}
			zmc_list_lock(false);
			fi.revision++;
			break;
		case ZF_M_PROPRIETES_DOSSIER: ouvre_proprietes(zf_dossier_affiche(&fi.v)); break;
		case ZF_M_CORBEILLE: fi_ouvre_page(P_CORBEILLE, 1); break;
		case ZF_M_OUVRIR_AVEC:
			if (fi.v.n_coches != 1 || fi.v.coches[0].dossier) break;
			snprintf(fi.avec, sizeof(fi.avec), "%s", fi.v.coches[0].chemin);
			zc_mime_de(fi.avec, fi.avec_mime, sizeof(fi.avec_mime));
			free(fi.applis);
			fi.n_applis = zc_applis_pour(fi.avec_mime, &fi.applis);
			fi.toujours = false;
			fi_ouvre_page(P_OUVRIR_AVEC, 1);
			break;
		case ZF_M_COPIER_VERS:
			fi.choix_op = ZF_OP_COPIE;
			snprintf(fi.choix, sizeof(fi.choix), "%s", zf_maison());
			fi_ouvre_page(P_CHOIX, 1);
			break;
		case ZF_M_FAVORI:
			for (int k = 0; k < fi.v.n_coches; k++) zf_favoris_ajoute(&fi.favoris, fi.v.coches[k].chemin);
			snprintf(fi.message, sizeof(fi.message), "%s", ZT_("added to favourites"));
			break;
		case ZF_M_TOUT_SELECTIONNER: {
			const struct zf_dossier *d = fi_dossier();
			for (int r = 0; d && r < d->n_montrees; r++) {
				char chemin[ZF_CHEMIN_MAX];
				const struct zf_entree *e = zf_dossier_ligne(d, r);
				if (zf_dossier_chemin(d, e, chemin, sizeof(chemin)))
					zf_coche_ajoute(&fi.v, chemin, e->taille, e->genre == ZF_DOSSIER);
			}
			fi.revision++;
			break;
		}
		case ZF_M_PROPRIETES:
			if (fi.v.n_coches > 0) ouvre_proprietes(fi.v.coches[0].chemin);
			break;
		}
		break;
	}
	case M_TRI: applique_tri(i); break;
	case M_SUPPRIMER:
		if (i == 0) {
			bool corbeille = fi.v.n_coches > 0;
			for (int k = 0; k < fi.v.n_coches && corbeille; k++)
				corbeille = zf_va_a_la_corbeille(&fi.v, fi.v.coches[k].chemin);
			lance_op(corbeille ? ZF_OP_CORBEILLE : ZF_OP_SUPPRIME, NULL);
		}
		break;
	case M_CONFLIT: {
		static const enum zf_conflit choix[] = { ZF_C_REMPLACE, ZF_C_GARDE_LES_DEUX, ZF_C_PASSE };
		if (i >= 0 && i < 3) zf_ops_repond(fi.ops, choix[i], fi.conflit_suite);
		break;
	}
	case M_CORB_SUPPR:
		if (i == 0) zc_corbeille_vue_supprimer(&fi.corb);
		fi.revision++;
		break;
	case M_CORB_PLUS:
		if (i == 0) zc_corbeille_vue_tout(&fi.corb);
		else if (i == 1) fi.menu = M_VIDER;
		fi.revision++;
		break;
	case M_VIDER:
		if (i == 0) zc_corbeille_vue_vider(&fi.corb);
		fi.revision++;
		break;
	case M_FAVORI:
		if (i == 0 && fi.jete_choisi >= 0 && fi.jete_choisi < fi.n_lignes) {
			zf_favoris_retire(&fi.favoris, fi.lignes[fi.jete_choisi].chemin);
			fi_recharge();
		}
		break;
	case M_AUCUN: break;
	}
}

static void cercle(enum zf_cercle c) {
	switch (c) {
	case ZF_C_AFFICHAGE:
		fi.v.tuiles = !fi.v.tuiles;
		fi.revision++;
		break;
	case ZF_C_SELECTION:
		if (fi.v.selection) zf_selection_sort(&fi.v);
		else zf_selection_entre(&fi.v);
		fi.revision++;
		break;
	case ZF_C_NOUVEAU_DOSSIER: {
		const char *d = zf_dossier_affiche(&fi.v);
		char nom[256];
		if (!d || zf_nouveau_dossier(d, ZT_("New folder"), nom, sizeof(nom)) != 0) {
			snprintf(fi.message, sizeof(fi.message), "%s", ZT_("the folder could not be made"));
			break;
		}
		/* tout de suite au renommage, le nom proposé présélectionné */
		zf_joint(fi.renomme, sizeof(fi.renomme), d, nom);
		snprintf(fi.saisie, sizeof(fi.saisie), "%s", nom);
		fi.saisie_active = true;
		zmc_keyboard(true);
		fi_ouvre_page(P_RENOMMER, 1);
		break;
	}
	case ZF_C_CHERCHER: fi_ouvre_page(P_RECHERCHE, 1); break;
	case ZF_C_RENOMMER:
		if (fi.v.n_coches != 1) break;
		snprintf(fi.renomme, sizeof(fi.renomme), "%s", fi.v.coches[0].chemin);
		snprintf(fi.saisie, sizeof(fi.saisie), "%s", zf_nom(fi.renomme));
		fi.saisie_active = true;
		zmc_keyboard(true);
		fi_ouvre_page(P_RENOMMER, 1);
		break;
	case ZF_C_DEPLACER:
		fi.choix_op = ZF_OP_DEPLACE;
		snprintf(fi.choix, sizeof(fi.choix), "%s", zf_dossier_affiche(&fi.v) ? zf_dossier_affiche(&fi.v) : zf_maison());
		fi_ouvre_page(P_CHOIX, 1);
		break;
	case ZF_C_DUPLIQUER: lance_op(ZF_OP_DUPLIQUE, NULL); break;
	case ZF_C_SUPPRIMER: fi.menu = M_SUPPRIMER; break;
	case ZF_C_PLUS: fi.menu = M_PLUS; break;
	}
}

static void valide_renommage(void) {
	int err = zf_renomme(fi.renomme, fi.saisie);
	if (err) {
		snprintf(fi.message, sizeof(fi.message), "%s",
			err == EEXIST ? ZT_("something already has that name here") :
			err == EINVAL ? ZT_("this name cannot be used") : strerror(err));
		zmc_redraw();
		return;
	}
	char parent[ZF_CHEMIN_MAX], nouveau[ZF_CHEMIN_MAX];
	if (zf_parent(parent, sizeof(parent), fi.renomme) && zf_joint(nouveau, sizeof(nouveau), parent, fi.saisie)) {
		zmc_list_lock(true);
		zf_etat_deplace(&fi.v, fi.renomme, nouveau);
		zmc_list_lock(false);
		zf_favoris_deplace(&fi.favoris, fi.renomme, nouveau);
	}
	zf_selection_sort(&fi.v);
	fi.saisie_active = false;
	zmc_keyboard(false);
	fi_ouvre_page(fi.v.page, -1);
}

static void activate(int action, int arg) {
	/* un menu ouvert : le pied ne répond pas, un toucher hors du menu le ferme */
	if (fi.menu != M_AUCUN && action != A_MENU_LIGNE && action != A_MENU_FERMER && action != A_CERCLE) {
		fi.menu = M_AUCUN;
		zmc_redraw();
		return;
	}
	switch (action) {
	case A_ONGLET: {
		enum zf_page vus[ZF_ONGLETS_VUS];
		int n = zf_onglets_vus(&fi.v, vus);
		if (arg >= 0 && arg < n && (int)vus[arg] != zmc.page) {
			int dir = (int)vus[arg] > zmc.page ? 1 : -1;
			fi_ouvre_page(vus[arg], dir);
		}
		break;
	}
	case A_CERCLE:
		if (fi.menu == M_CONFLIT) {	/* le seul cercle d'un menu : « pour la suite » */
			fi.conflit_suite = !fi.conflit_suite;
			break;
		}
		cercle((enum zf_cercle)arg);
		break;
	case A_LIGNE: touche_ligne(arg); break;
	case A_COCHE: coche_entree(arg); break;
	case A_MENU_LIGNE: ligne_de_menu(arg); break;
	case A_MENU_FERMER:
		if (fi.menu == M_CONFLIT) zf_ops_repond(fi.ops, ZF_C_PASSE, false);	/* fermé : passé */
		fi.menu = M_AUCUN;
		break;
	case A_SAISIE:
		fi.saisie_active = true;
		zmc_keyboard(true);
		break;
	case A_ANNULER_OP: zf_ops_annule(fi.ops); break;
	case A_INVITE_OUI:
	case A_INVITE_NON:
		zf_invite_repond(&fi.v, action == A_INVITE_OUI);
		if (fi.v.racine && fi.v.page == ZF_RACINE) fi_ouvre_page(P_RACINE, 1);
		break;
	case A_CORB_LIGNE:
		zc_corbeille_vue_toucher(&fi.corb, arg);
		fi.revision++;
		break;
	case A_CORB_REST: {
		int n = zc_corbeille_vue_restaurer(&fi.corb);
		if (n > 0) snprintf(fi.message, sizeof(fi.message), ZT_(n == 1 ? "%d item restored" : "%d items restored"), n);
		fi.revision++;
		break;
	}
	case A_CORB_SUPPR: fi.menu = M_CORB_SUPPR; break;
	case A_CORB_PLUS: fi.menu = M_CORB_PLUS; break;
	case A_CHOIX_ICI: {
		lance_op(fi.choix_op, fi.choix);
		fi_ouvre_page(fi.v.page, -1);
		break;
	}
	case A_CHOIX_MONTE: {
		char parent[ZF_CHEMIN_MAX];
		if (zf_parent(parent, sizeof(parent), fi.choix)) {
			snprintf(fi.choix, sizeof(fi.choix), "%s", parent);
			fi_recharge();
		}
		break;
	}
	case A_VALIDER: valide_renommage(); break;
	case A_ABANDON:
		fi.saisie_active = false;
		zmc_keyboard(false);
		fi_ouvre_page(fi.v.page, -1);
		break;
	case A_MONTE:
		if (zf_monte(&fi.v)) charge_dossier(false);
		break;
	case A_TOUJOURS: fi.toujours = !fi.toujours; break;
	case A_APPLI:
		if (arg < 0 || arg >= fi.n_applis) break;
		if (fi.toujours) zc_appli_retenir(fi.avec_mime, fi.applis[arg].id);
		if (!zc_ouvrir_avec(fi.avec, &fi.applis[arg]))
			snprintf(fi.message, sizeof(fi.message), "%s", ZT_("this app could not be started"));
		else {
			zf_selection_sort(&fi.v);
			fi_ouvre_page(fi.v.page, -1);
		}
		break;
	}
	zmc_redraw();
}

static bool hold(int action, int arg) {
	if (action != A_LIGNE) return false;
	switch (zmc.page) {
	case P_EXPLORER:
	case P_RACINE:
		coche_entree(arg);	/* appui long : entrée en sélection */
		break;
	case P_RECENTS:
	case P_RECHERCHE:
		if (arg < 0 || arg >= fi.n_lignes) return false;
		zf_coche_bascule(&fi.v, fi.lignes[arg].chemin, fi.lignes[arg].taille, fi.lignes[arg].dossier);
		fi.revision++;
		break;
	case P_FAVORIS:
		fi.jete_choisi = arg;
		fi.menu = M_FAVORI;
		break;
	default:
		return false;
	}
	zmc_redraw();
	return true;
}

static void text(const char *typed) {
	if (!fi.saisie_active) return;
	if (!strcmp(typed, "\n")) {
		if (zmc.page == P_RENOMMER) valide_renommage();
		else {
			fi.saisie_active = false;
			zmc_keyboard(false);
		}
		return;
	}
	char *cible = zmc.page == P_RECHERCHE ? fi.mots : fi.saisie;
	size_t place = zmc.page == P_RECHERCHE ? sizeof(fi.mots) : sizeof(fi.saisie);
	/* au curseur, pas en fin de texte (0315 du shell 3 : insérer, effacer
	 * avant le curseur, remplacer la sélection ; rien au-delà de la place) */
	zmc_edit(cible, place, typed);
	if (zmc.page == P_RECHERCHE) zmc_every(300, lance_recherche);	/* 300 ms après la dernière frappe */
	zmc_redraw();
}

static bool back(void) {
	if (fi.menu != M_AUCUN) {
		if (fi.menu == M_CONFLIT) zf_ops_repond(fi.ops, ZF_C_PASSE, false);
		fi.menu = M_AUCUN;
		zmc_redraw();
		return true;
	}
	if (fi.saisie_active) {
		fi.saisie_active = false;
		zmc_keyboard(false);
		if (zmc.page != P_RENOMMER) {
			zmc_redraw();
			return true;
		}
	}
	if (zmc.page >= ZF_N_PAGES) {
		if (zmc.page == P_PROPRIETES) zf_mesure_arrete(fi.mesure);
		fi_ouvre_page(fi.v.page, -1);
		return true;
	}
	enum zf_page avant = fi.v.page;
	const char *d = zf_dossier_affiche(&fi.v);
	char avant_d[ZF_CHEMIN_MAX] = "";
	if (d) snprintf(avant_d, sizeof(avant_d), "%s", d);
	bool sel = fi.v.selection;
	if (!zf_retour(&fi.v)) return false;
	if (fi.v.page != avant) fi_ouvre_page(fi.v.page, -1);
	else if (!sel && zf_dossier_affiche(&fi.v) && strcmp(avant_d, zf_dossier_affiche(&fi.v))) charge_dossier(false);
	fi.revision++;
	zmc_redraw();
	return true;
}

/* ---- glissement sur le pied (correctif 0306) : onglets et geste de la racine ---- */

#define GLISSE_PT	60.0	/* au-delà : on change d'onglet au lever */
#define TIRE_PT		40.0	/* au-delà vers la gauche : le geste de la racine regarde */

static struct { bool a_nous; int id; double x0; double dx; } doigt;

void fi_echeance_racine(void) {
	zmc_every(0, NULL);	/* une seule fois */
	if (zf_geste_echeance(&fi.v) == ZF_G_INVITE) {
		zmc_haptic("heavy");	/* Q15 : aucun indice à l'écran, une vibration */
		zmc_redraw();
	}
}

static void geste(enum zf_geste g) {
	if (g == ZF_G_ARMER) zmc_every(ZF_GESTE_MS, fi_echeance_racine);
	else if (g == ZF_G_COUPER) zmc_every(0, NULL);
}

static bool touch(int phase, int id, double x, double y, uint32_t time) {
	(void)time;
	if (phase == 0) {
		/* seulement un doigt du pied d'un onglet (0306) : la page garde
		 * son défilement, ses touchers et ses appuis longs */
		double haut = zmc.height - zmc.safe_bottom - fi_hauteur_pied(zmc.page);
		if (zmc.page >= ZF_N_PAGES || y < haut || fi.menu != M_AUCUN || fi.v.invite) return false;
		doigt.a_nous = true;
		doigt.id = id;
		doigt.x0 = x;
		doigt.dx = 0;
		return true;
	}
	if (!doigt.a_nous || id != doigt.id) return false;
	if (phase == 1) {
		doigt.dx = x - doigt.x0;
		/* tirer vers la gauche, au-delà du dernier onglet : zf-etat décide */
		if (doigt.dx < -TIRE_PT) geste(zf_geste_tire(&fi.v, x));
		else geste(zf_geste_leve(&fi.v));
		return true;
	}
	/* lever (2) ou annulation (3) */
	doigt.a_nous = false;
	geste(zf_geste_leve(&fi.v));
	if (phase == 2 && !fi.v.invite && (doigt.dx > GLISSE_PT || doigt.dx < -GLISSE_PT)) {
		/* le doigt part à gauche : l'onglet de droite arrive ; à la butée, rien */
		int voisine = zf_page_voisine(&fi.v, doigt.dx < 0 ? 1 : -1);
		if (voisine >= 0) fi_ouvre_page(voisine, doigt.dx < 0 ? 1 : -1);
	}
	zmc_redraw();
	return true;
}

static void arrived(int page) {
	recharge(page);
}

const struct zmc_app fichiers_appli = {
	.app_id = "ztfiles", .title = "Files", .caps = "FILES",
	.render = fi_render, .activate = activate, .back = back, .hold = hold, .text = text,
	.arrived = arrived, .footer = fi_footer, .touch = touch,
};

void fichiers_init(const char *depart) {
	zc_init("fichiers");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
	memset(&fi, 0, sizeof(fi));
	fi.instance = -1;
	fi.veille_de = -1;
	fi.jete_choisi = -1;
	zf_etat_init(&fi.v, depart);
	for (int k = 0; k < 2; k++) zf_dossier_init(&fi.dossier[k]);
	zf_dossier_init(&fi.choix_d);
	zf_favoris_charge(&fi.favoris);
	/* la corbeille : ce qui a plus de trente jours part, au lancement seulement */
	zc_corbeille_purger(30);
	fi.corb.action = A_CORB_LIGNE;
	fi.chargeur = zf_chargeur_cree();
	fi.recherche = zf_recherche_cree();
	fi.ops = zf_ops_cree();
	fi.mesure = zf_mesure_cree();
	if (fi.chargeur) zmc_watch_fd(zf_chargeur_fd(fi.chargeur), sur_chargeur, NULL);
	if (zf_veille_init(&fi.veille)) zmc_watch_fd(fi.veille.fd, sur_veille, NULL);
	if (fi.recherche) zmc_watch_fd(zf_recherche_fd(fi.recherche), sur_recherche, NULL);
	if (fi.ops) zmc_watch_fd(zf_ops_fd(fi.ops), sur_ops, NULL);
	if (fi.mesure) zmc_watch_fd(zf_mesure_fd(fi.mesure), sur_mesure, NULL);
	zmc.page = P_EXPLORER;
	charge_dossier(true);
}

/* Pour --render (demande du shell 2) : attend que le dossier de l'onglet
 * actif soit lu, `ms` au plus, sans boucle du cœur. */
void fichiers_attend_lecture(int ms) {
	if (!fi.chargeur || !zf_dossier_affiche(&fi.v)) return;
	int k = rang_dossier();
	for (int t = 0; t < ms && fi.dossier[k].etat == ZF_CHARGEMENT; t += 10) {
		struct pollfd p = { zf_chargeur_fd(fi.chargeur), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) sur_chargeur(p.fd, NULL);
	}
}

/* Main loop helpers for main.c and the tests. */
void fichiers_instance(int fd) {
	fi.instance = fd;
	if (fd >= 0) zmc_watch_fd(fd, sur_instance, NULL);
}

void fichiers_fin(void) {
	zf_recherche_detruit(fi.recherche);
	zf_ops_detruit(fi.ops);
	zf_mesure_detruit(fi.mesure);
	zf_chargeur_detruit(fi.chargeur);
	zf_veille_ferme(&fi.veille);
	zf_resultats_libere(&fi.res);
	fi_lignes_vide();
	free(fi.lignes);
	zc_corbeille_vue_liberer(&fi.corb);
	zf_favoris_libere(&fi.favoris);
	free(fi.applis);
	for (int k = 0; k < 2; k++) zf_dossier_libere(&fi.dossier[k]);
	zf_dossier_libere(&fi.choix_d);
	zf_etat_libere(&fi.v);
	zf_instance_rend(fi.instance, "ztfiles.sock");
}
