// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : l'appli. État, actions, travaux (un à la fois, sur le fil de
// zm-travaux, suivis par la boucle du cœur). Rien ne tourne au repos ; rien
// n'est téléchargé sans qu'on le demande, sauf le catalogue au premier
// lancement (il n'y en a pas encore).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "magasin.h"
#include "zc-util.h"
#include "zm-liste.h"

#include <errno.h>
#include <glib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

struct magasin mg;

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

const char *magasin_titre(int page) {
	switch (page) {
	case P_CATALOGUE: return "catalogue";
	case P_INSTALLEES: return "installed";
	case P_RECHERCHE: return "search";
	case P_DETAIL: return mg.choisi >= 0 && mg.choisi < mg.cat.n ? mg.cat.applis[mg.choisi].nom : "";
	}
	return "";
}

/* ---- lecture ---- */

static void libere_icones(void) {
	for (int i = 0; mg.icones && i < mg.cat.n; i++)
		if (mg.icones[i]) cairo_surface_destroy(mg.icones[i]);
	free(mg.icones);
	mg.icones = NULL;
}

bool magasin_installee(const char *id) {
	for (int i = 0; i < mg.n_installees; i++)
		if (!strcmp(mg.installees[i], id)) return true;
	return false;
}

bool magasin_a_maj(const char *id) {
	for (int i = 0; i < mg.n_maj; i++)
		if (!strcmp(mg.maj[i], id)) return true;
	return false;
}

void magasin_recharge(void) {
	zmc_list_lock(true);
	libere_icones();
	zm_catalogue_libere(&mg.cat);
	zm_ids_libere(mg.installees, mg.n_installees);
	mg.installees = NULL;
	char *dossier = mg.installation ? strdup(mg.installation) : zm_dossier_flatpak();
	char *cat = zm_chemin_catalogue(dossier, mg.depot, zm_arch());
	char *ico = zm_chemin_icones(dossier, mg.depot, zm_arch());
	/* la langue des Paramètres : « en-GB » s'écrit « en_GB » dans AppStream */
	char langue[16];
	snprintf(langue, sizeof(langue), "%s", zt_lang_code(zt_lang()));
	for (char *c = langue; *c; c++)
		if (*c == '-') *c = '_';
	zm_catalogue_lit(&mg.cat, cat, ico, langue, zm_arch(), mg.filtre.n ? &mg.filtre : NULL);
	/* les applis que l'utilisateur a ajoutées lui-même (ztstore autoriser) :
	 * marquées « ajoutée par vous, pas encore essayée par ztOS » */
	char **ajoutees;
	int n_ajoutees = zm_liste_autorisees(&ajoutees);
	for (int i = 0; i < mg.cat.n; i++)
		for (int k = 0; k < n_ajoutees && !mg.cat.applis[i].ajoutee; k++)
			mg.cat.applis[i].ajoutee = !strcmp(mg.cat.applis[i].id, ajoutees[k]);
	zm_ids_libere(ajoutees, n_ajoutees);
	/* les dépôts que l'utilisateur a ajoutés (ztstore depot ajouter) : tout
	 * leur catalogue, sans filtre (c'est son choix), marqué de même */
	struct zm_depot_u *d;
	int n_depots = zm_liste_depots(&d);
	for (int k = 0; k < n_depots; k++) {
		char *c2 = zm_chemin_catalogue(dossier, d[k].nom, zm_arch());
		char *i2 = zm_chemin_icones(dossier, d[k].nom, zm_arch());
		struct zm_catalogue autre;
		if (zm_catalogue_lit(&autre, c2, i2, langue, zm_arch(), NULL) == 0) {
			for (int i = 0; i < autre.n; i++) autre.applis[i].ajoutee = true;
			zm_catalogue_fusionne(&mg.cat, &autre, d[k].nom);
		}
		free(c2);
		free(i2);
	}
	g_free(d);
	mg.n_installees = zm_installees(dossier, &mg.installees);
	mg.icones = calloc((size_t)(mg.cat.n ? mg.cat.n : 1), sizeof(*mg.icones));
	for (int i = 0; mg.icones && i < mg.cat.n; i++) {
		if (!mg.cat.applis[i].icone) continue;
		cairo_surface_t *s = cairo_image_surface_create_from_png(mg.cat.applis[i].icone);
		if (cairo_surface_status(s) == CAIRO_STATUS_SUCCESS) mg.icones[i] = s;
		else cairo_surface_destroy(s);
	}
	free(cat);
	free(ico);
	free(dossier);
	mg.revision++;
	zmc_list_lock(false);
}

void magasin_page(int page) {
	zmc_list_lock(true);
	mg.n_liste = 0;
	int max = (int)(sizeof(mg.liste) / sizeof(mg.liste[0]));
	switch (page) {
	case P_CATALOGUE:
		/* ce qui convient au téléphone d'abord, puis le reste, par nom */
		for (int pass = 0; pass < 2; pass++)
			for (int i = 0; i < mg.cat.n && mg.n_liste < max; i++)
				if (mg.cat.applis[i].telephone == (pass == 0)) mg.liste[mg.n_liste++] = i;
		break;
	case P_INSTALLEES:
		for (int i = 0; i < mg.cat.n && mg.n_liste < max; i++)
			if (magasin_installee(mg.cat.applis[i].id)) mg.liste[mg.n_liste++] = i;
		break;
	case P_RECHERCHE:
		mg.n_liste = zm_cherche(&mg.cat, mg.mots, mg.liste, RESULTATS_MAX);
		break;
	}
	mg.revision++;
	zmc_list_lock(false);
}

/* ---- travaux ---- */

static bool garde_reseau(enum zm_quoi q) {
	return q == ZM_CATALOGUE || q == ZM_CHERCHER_MAJ;
}

static int64_t maintenant_ms(void) {
	return g_get_monotonic_time() / 1000;
}

bool magasin_veille_reseau(int64_t ms) {
	if (!mg.travail || !garde_reseau(mg.avance.quoi) || mg.sans_reponse) return false;
	if (mg.avance.pourcent != mg.vu_pourcent || mg.avance.operation != mg.vu_operation || mg.avance.vie != mg.vu_vie) {
		mg.vu_pourcent = mg.avance.pourcent;
		mg.vu_operation = mg.avance.operation;
		mg.vu_vie = mg.avance.vie;
		mg.vu_ms = ms;
		return false;
	}
	if (ms - mg.vu_ms < MAGASIN_SANS_REPONSE_MS) return false;
	/* la raison tout de suite, sans attendre que l'annulation aboutisse */
	mg.sans_reponse = true;
	snprintf(mg.message, sizeof(mg.message), "%s", ZT_("no answer from the store's server: tap refresh to try again"));
	if (mg.travaux) zm_travaux_annule(mg.travaux);
	zmc_redraw();
	return true;
}

bool magasin_veille_demarrage(int64_t ms) {
	if (!mg.demarre[0] || ms - mg.demarre_ms < MAGASIN_DEMARRAGE_MS) return false;
	mg.demarre[0] = 0;
	mg.message[0] = 0;
	zmc_redraw();
	return true;
}

/* Une seule minuterie pour l'appli (zmc_every) : le garde-fou du réseau et
 * l'état « démarrage » la partagent ; elle s'arrête quand aucun n'en a besoin. */
static void tic(void) {
	int64_t ms = maintenant_ms();
	magasin_veille_reseau(ms);
	magasin_veille_demarrage(ms);
	if (!(mg.travail && garde_reseau(mg.avance.quoi)) && !mg.demarre[0]) zmc_every(0, NULL);
}

static void lance(enum zm_quoi quoi, const char *id, bool donnees) {
	if (!mg.travaux || mg.travail) return;
	/* le dépôt : installer, celui d'où vient l'appli (un dépôt ajouté par
	 * l'utilisateur, ou celui du Store) ; le catalogue, tous (nom vide) */
	const char *depot = mg.depot;
	if (quoi == ZM_CATALOGUE) depot = "";
	if (quoi == ZM_INSTALLER && id) {
		const struct zm_appli *a = zm_catalogue_trouve(&mg.cat, id);
		if (a && a->depot) depot = a->depot;
	}
	if (!zm_travaux_lance(mg.travaux, quoi, id, depot, donnees)) return;
	memset(&mg.avance, 0, sizeof(mg.avance));
	mg.avance.quoi = quoi;
	mg.travail = true;
	mg.message[0] = 0;
	mg.sans_reponse = false;
	mg.vu_ms = maintenant_ms();
	mg.vu_pourcent = mg.vu_operation = 0;
	mg.vu_vie = 0;
	if (garde_reseau(quoi)) zmc_every(1000, tic);
	zmc_redraw();
}

static const char *texte_erreur(int e) {
	switch (e) {
	case 0: return "";
	case ECANCELED: return "canceled";
	case ENOENT: return "not found in the store";
	case EEXIST: return "already installed";
	case ENXIO: return "the store is not set up";
	case ENOSPC: return "not enough space left on the phone";
	case ENETUNREACH: return "no network: try again later";
	default: return "it did not work";
	}
}

void magasin_recolte(void) {
	if (!mg.travaux || !zm_travaux_recolte(mg.travaux, &mg.avance)) return;
	if (mg.avance.fini) {
		mg.travail = false;
		const struct zm_avance *a = &mg.avance;
		/* coupé par le garde-fou : la raison déjà dite reste (pas « annulé ») */
		if (a->erreur && !(mg.sans_reponse && a->erreur == ECANCELED))
			snprintf(mg.message, sizeof(mg.message), "%s", ZT_(texte_erreur(a->erreur)));
		if (a->quoi == ZM_CHERCHER_MAJ && !a->erreur) {
			mg.n_maj = a->n_maj;
			memcpy(mg.maj, a->maj, sizeof(mg.maj));
			mg.maj_cherchees = true;
		}
		if (a->quoi == ZM_METTRE_A_JOUR && !a->erreur) {
			/* ce qui vient d'être mis à jour n'en a plus */
			int k = 0;
			for (int i = 0; i < mg.n_maj; i++)
				if (a->id[0] && strcmp(mg.maj[i], a->id)) memcpy(mg.maj[k++], mg.maj[i], 256);
			mg.n_maj = a->id[0] ? k : 0;
		}
		magasin_recharge();
		magasin_page(zmc.page < P_DETAIL ? zmc.page : P_CATALOGUE);
	}
	zmc_redraw();
}

static void sur_travaux(int fd, void *data) {
	(void)fd; (void)data;
	magasin_recolte();
}

/* ---- actions ---- */

static void ouvre(int page, int dir) {
	mg.menu_retirer = false;
	if (page < P_DETAIL) magasin_page(page);
	if (zmc.page != page) zmc_go(page, dir);
	zmc_redraw();
}

static void lance_appli(const struct zm_appli *a) {
	/* déjà en train de démarrer : un second toucher n'en lance pas une seconde */
	if (mg.demarre[0] && !strcmp(mg.demarre, a->id)) return;
	const char *argv[] = { "flatpak", "run", a->id, NULL };
	if (!zc_lancer(argv)) {
		mg.demarre[0] = 0;
		snprintf(mg.message, sizeof(mg.message), "%s", ZT_("it did not start"));
		return;
	}
	snprintf(mg.demarre, sizeof(mg.demarre), "%s", a->id);
	mg.demarre_ms = maintenant_ms();
	snprintf(mg.message, sizeof(mg.message), ZT_("%s is starting: the first opening can take a while"), a->nom);
	zmc_every(1000, tic);
}

static void activate(int action, int arg) {
	const struct zm_appli *a = mg.choisi >= 0 && mg.choisi < mg.cat.n ? &mg.cat.applis[mg.choisi] : NULL;
	/* un toucher dans le Store pendant un démarrage : on est revenu ici,
	 * l'état « démarrage » n'a plus lieu d'être */
	if (mg.demarre[0] && action != A_OUVRIR) {
		mg.demarre[0] = 0;
		mg.message[0] = 0;
	}
	if (mg.menu_retirer && action != A_MENU_LIGNE && action != A_MENU_FERMER) {
		mg.menu_retirer = false;
		zmc_redraw();
		return;
	}
	switch (action) {
	case A_ONGLET:
		if (arg >= 0 && arg < N_ONGLETS && arg != zmc.page) ouvre(arg, arg > zmc.page ? 1 : -1);
		break;
	case A_LIGNE:
		if (arg >= 0 && arg < mg.n_liste) {
			mg.choisi = mg.liste[arg];
			mg.message[0] = 0;
			ouvre(P_DETAIL, 1);
		}
		break;
	case A_INSTALLER: if (a) lance(ZM_INSTALLER, a->id, false); break;
	case A_METTRE_A_JOUR: lance(ZM_METTRE_A_JOUR, a && zmc.page == P_DETAIL ? a->id : NULL, false); break;
	case A_RETIRER: mg.menu_retirer = true; break;
	case A_OUVRIR: if (a) lance_appli(a); break;
	case A_ACTUALISER: lance(zmc.page == P_INSTALLEES ? ZM_CHERCHER_MAJ : ZM_CATALOGUE, NULL, false); break;
	case A_CHERCHER: ouvre(P_RECHERCHE, 1); break;
	case A_ANNULER: if (mg.travaux) zm_travaux_annule(mg.travaux); break;
	case A_SAISIE:
		mg.saisie = true;
		zmc_keyboard(true);
		break;
	case A_MENU_LIGNE:
		mg.menu_retirer = false;
		if (a && arg <= 1) lance(ZM_RETIRER, a->id, arg == 1);	/* 1 : avec ses données */
		break;
	case A_MENU_FERMER: mg.menu_retirer = false; break;
	}
	zmc_redraw();
}


static void text(const char *t) {
	if (!mg.saisie) return;
	if (!strcmp(t, "\n")) {
		mg.saisie = false;
		zmc_keyboard(false);
	} else zmc_edit(mg.mots, sizeof(mg.mots), t);	/* au curseur (0315 du shell 3) */
	magasin_page(P_RECHERCHE);	/* le catalogue est petit (le filtre) : à chaque frappe */
	zmc_redraw();
}

static bool back(void) {
	if (mg.menu_retirer) {
		mg.menu_retirer = false;
		zmc_redraw();
		return true;
	}
	if (mg.saisie) {
		mg.saisie = false;
		zmc_keyboard(false);
		zmc_redraw();
		return true;
	}
	if (zmc.page == P_DETAIL) {
		ouvre(P_CATALOGUE, -1);
		return true;
	}
	return false;
}

static void arrived(int page) {
	if (page < P_DETAIL) magasin_page(page);
}

const struct zmc_app magasin_appli = {
	.app_id = "ztstore", .title = "Store", .caps = "STORE",
	.render = magasin_render, .activate = activate, .back = back, .text = text, .arrived = arrived,
	.footer = magasin_footer,
};

void magasin_langues(void) {
	static bool fait;
	if (fait) return;
	fait = true;
	zc_init("magasin");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
}

const char *magasin_depot(void) {
	const char *v = getenv("ZM_DEPOT");
	bool bon = v && *v && strlen(v) < 64;
	for (const char *c = v; bon && *c; c++) bon = (*c >= 'a' && *c <= 'z') || (*c >= '0' && *c <= '9') || *c == '-' || *c == '_';
	return bon ? v : "flathub";
}

const char *magasin_partage(void) {
	const char *v = getenv("ZM_PARTAGE");
	return v && v[0] == '/' ? v : "/usr/share/ztos/magasin";
}

int magasin_applique_filtre(const char *installation, const char *depot, char *filtre, size_t n) {
	char systeme[1100], repo[1100];
	snprintf(systeme, sizeof(systeme), "%s/%s.filtre", magasin_partage(), depot);
	snprintf(repo, sizeof(repo), "%s/%s.flatpakrepo", magasin_partage(), depot);
	if (access(repo, R_OK) != 0 || access(systeme, R_OK) != 0) return ENXIO;
	/* la liste du système, plus celle de l'utilisateur ; si elle ne peut
	 * être recomposée (données pleines, illisibles), celle du système seule */
	char *compose = zm_liste_chemin_filtre(depot);
	const char *f = zm_liste_compose_filtre(systeme, compose) == 0 ? compose : systeme;
	if (filtre) snprintf(filtre, n, "%s", f);
	int r = zm_depot_ajoute(installation, depot, repo, f);
	g_free(compose);
	return r;
}

void magasin_init(void) {
	magasin_langues();
	memset(&mg, 0, sizeof(mg));
	mg.choisi = -1;
	const char *v = getenv("ZM_INSTALLATION");
	mg.installation = v && v[0] == '/' ? strdup(v) : NULL;
	snprintf(mg.depot, sizeof(mg.depot), "%s", magasin_depot());
	snprintf(mg.partage, sizeof(mg.partage), "%s", magasin_partage());
	/* le dépôt, par utilisateur : ajouté s'il manque (sans réseau ; la clé
	 * est dans le fichier livré), avec le filtre recomposé : celui du
	 * système, plus les applis que l'utilisateur a ajoutées (zm-liste.h) */
	char filtre[1100];
	mg.disponible = magasin_applique_filtre(mg.installation, mg.depot, filtre, sizeof(filtre)) == 0;
	if (mg.disponible) zm_filtre_lit(&mg.filtre, filtre);
	mg.travaux = zm_travaux_cree(mg.installation);
	if (mg.travaux) zmc_watch_fd(zm_travaux_fd(mg.travaux), sur_travaux, NULL);
	magasin_recharge();
	magasin_page(P_CATALOGUE);
	/* premier lancement : pas encore de catalogue, on le demande (le seul
	 * téléchargement qui part sans toucher) */
	if (mg.disponible && mg.cat.lues == 0 && !getenv("ZM_SANS_RESEAU")) lance(ZM_CATALOGUE, NULL, false);
}

/* Le mode d'exemple (demande du shell 2, visuels de la vitrine, transmise
 * par le shell 3) : un catalogue inventé, en mémoire, sans dépôt, sans
 * Flatpak et sans aucun travail. Les noms sont ceux d'applis réelles de
 * Flathub ; les textes et les tailles sont inventés. */
static void exemple_appli(const char *id, const char *nom, const char *resume, const char *dev,
		const char *licence, bool telephone, int64_t telechargement, int64_t installe, const char *description) {
	struct zm_appli *plus = g_renew(struct zm_appli, mg.cat.applis, mg.cat.n + 1);
	mg.cat.applis = plus;
	struct zm_appli *a = &mg.cat.applis[mg.cat.n++];
	memset(a, 0, sizeof(*a));
	a->id = g_strdup(id);
	a->nom = g_strdup(nom);
	a->resume = g_strdup(resume);
	a->developpeur = g_strdup(dev);
	a->licence = g_strdup(licence);
	a->telephone = telephone;
	a->telechargement = telechargement;
	a->installe = installe;
	a->description = g_strdup(description);
	a->bundle = g_strdup_printf("app/%s/aarch64/stable", id);
}

void magasin_exemple(void) {
	zmc_list_lock(true);
	libere_icones();
	zm_catalogue_libere(&mg.cat);
	zm_ids_libere(mg.installees, mg.n_installees);
	exemple_appli("com.brave.Browser", "Brave", "Navigateur web rapide et privé", "Brave Software",
		"MPL-2.0", true, 112 << 20, 386 << 20,
		"Un navigateur qui bloque les pisteurs et les publicités.\n\n• onglets privés\n• synchronisation chiffrée");
	exemple_appli("org.gnome.Calculator", "Calculatrice", "Calculs simples, scientifiques et financiers",
		"The GNOME Project", "GPL-3.0-or-later", true, 2 << 20, 7 << 20,
		"Une calculatrice pour tous les jours, avec un mode scientifique et les conversions d'unités.");
	exemple_appli("org.gnome.Podcasts", "Podcasts", "Écouter ses émissions préférées", "The GNOME Project",
		"GPL-3.0-or-later", true, 9 << 20, 31 << 20, "Abonnez-vous, téléchargez, écoutez hors ligne.");
	exemple_appli("org.gnome.Maps", "Cartes", "Trouver un lieu, un itinéraire", "The GNOME Project",
		"GPL-2.0-or-later", true, 14 << 20, 52 << 20, "Cartes libres d'OpenStreetMap.");
	exemple_appli("org.kde.kdenlive", "Kdenlive", "Montage vidéo", "KDE", "GPL-3.0-or-later", false,
		146 << 20, 512 << 20, "Un logiciel de montage vidéo complet, fait pour un ordinateur.");
	mg.cat.lues = mg.cat.n;
	mg.icones = calloc((size_t)mg.cat.n, sizeof(*mg.icones));	/* pas d'icône : l'initiale */
	mg.n_installees = 2;
	mg.installees = g_new0(char *, 2);
	mg.installees[0] = g_strdup("com.brave.Browser");
	mg.installees[1] = g_strdup("org.gnome.Calculator");
	mg.n_maj = 1;
	snprintf(mg.maj[0], sizeof(mg.maj[0]), "%s", "com.brave.Browser");
	mg.maj_cherchees = true;
	mg.disponible = true;
	mg.choisi = 1;	/* la fiche : la Calculatrice */
	mg.revision++;
	zmc_list_lock(false);
}

void magasin_fin(void) {
	zm_travaux_detruit(mg.travaux);
	libere_icones();
	zm_catalogue_libere(&mg.cat);
	zm_ids_libere(mg.installees, mg.n_installees);
	zm_filtre_libere(&mg.filtre);
	free(mg.installation);
}
