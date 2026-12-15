// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/contacts : Contacts (ztcontacts), sur la base de téléphonie
 * (applis/commun/telephonie, zct). Pages :
 *   liste	favoris en tête, puis tout le monde sous sa lettre (sans accents :
 *		« Élodie » sous E) ; vignette : photo, sinon pastille à initiales ;
 *		nouveau, chercher, Google ; appui long : modifier, supprimer.
 *   fiche	bandeau de 150 points (photo ou monogramme), nom, « surnom ·
 *		favori », appeler (un par numéro), SMS, e-mail, adresse, appel
 *		rapide relié à Téléphone, note ; favori, modifier, exporter,
 *		supprimer (deux fois).
 *   modifier	edition.c.
 *   chercher	nom, surnom, société, numéro (06… ou +33…), sans accents.
 *   google	l'état de zrn-contacts-sync.
 * Modèle lu en entier : contacts/ztcontacts.c de ztMETRO 0.5.3.3 (pages,
 * liste à lettres, menu à l'appui long, double appui pour supprimer) ; tout
 * le code est à nous. Rien ne tourne au repos : la base et l'état de Google
 * sont suivis par inotify, plus de minuterie de 2 s.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <unistd.h>
#include "contacts.h"

#define MARGE ZMC_MARGIN
#define LIGNE_H 58
#define TETE_FAVORIS (-1000)

static const char LETTRES[] = "#ABCDEFGHIJKLMNOPQRSTUVWXYZ";
static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

struct contacts ct = { .menu_pour = -1, .focus = -1 };

/* ---- données ---------------------------------------------------------------- */

static char lettre_de(const struct zct_ligne *l)
{
	char c = l->tri[0];
	return c >= 'a' && c <= 'z' ? (char)(c - 32) : '#';
}

struct tableau { struct zct_ligne **tab; int *n, cap; };

static bool garder(const struct zct_ligne *l, void *arg)
{
	struct tableau *t = arg;
	if (*t->n >= t->cap) {
		int cap = t->cap ? t->cap * 2 : 64;
		struct zct_ligne *p = realloc(*t->tab, (size_t)cap * sizeof(*p));
		if (!p)
			return false;
		*t->tab = p;
		t->cap = cap;
	}
	(*t->tab)[(*t->n)++] = *l;
	return true;
}

static uint64_t fnv(uint64_t h, const char *s)
{
	for (; *s; s++)
		h = (h ^ (unsigned char)*s) * 0x100000001b3ULL;
	return h;
}

void contacts_recharger(void)
{
	zmc_list_lock(true);
	ct.n_lignes = 0;
	/* favoris d'abord (en double : ils restent aussi sous leur lettre) */
	struct tableau tab = { &ct.lignes, &ct.n_lignes, ct.cap_lignes };
	int favoris = zct_contact_lister(ct.t, NULL, 1, 0, 0, garder, &tab);
	zct_contact_lister(ct.t, NULL, 0, 0, 0, garder, &tab);
	ct.cap_lignes = tab.cap;
	free(ct.rangs);
	ct.rangs = malloc(sizeof(int) * (size_t)(ct.n_lignes * 2 + 30));
	ct.n_rangs = 0;
	uint64_t h = 0xcbf29ce484222325ULL;
	char lettre = 0;
	for (int i = 0; ct.rangs && i < ct.n_lignes; i++) {
		const struct zct_ligne *l = &ct.lignes[i];
		if (i == 0 && favoris > 0)
			ct.rangs[ct.n_rangs++] = TETE_FAVORIS;
		if (i >= favoris && lettre_de(l) != lettre) {
			lettre = lettre_de(l);
			ct.rangs[ct.n_rangs++] = -1 - lettre;
		}
		ct.rangs[ct.n_rangs++] = i;
		h = fnv(h, l->affichage);
		h = fnv(h, l->photo);
		h = fnv(h, l->favori ? "*" : ".");
	}
	ct.revision = h ^ (uint64_t)ct.n_rangs;
	zmc_list_lock(false);
}

static void chercher(void)
{
	ct.n_trouves = 0;
	static int cap;
	struct tableau tab = { &ct.trouves, &ct.n_trouves, cap };
	if (ct.requete[0])
		zct_contact_lister(ct.t, ct.requete, 0, 0, 50, garder, &tab);
	cap = tab.cap;
}

bool contacts_ouvrir_fiche(int64_t id, int depuis)
{
	struct zct_contact c;
	if (zct_contact_lire(ct.t, id, &c) != ZCT_OK)
		return false;
	zct_contact_liberer(&ct.fiche);
	ct.fiche = c;
	ct.fiche_depuis = depuis;
	ct.confirmer = false;
	ct.note[0] = 0;
	return true;
}

/* ---- petits dessins ---------------------------------------------------------- */

/* La vignette d'une personne : sa photo, sinon sa pastille (couleur stable par fiche). */
static void vignette(cairo_t *cr, double x, double y, double cote, const char *photo, const char *uid,
		const char *prenom, const char *nom, const char *affichage)
{
	int px = (int)(cote * (zmc.scale > 0 ? zmc.scale : 1));
	cairo_surface_t *s = photo && photo[0] ? photo_contact(ct.t, photo, px) : NULL;
	if (s) {
		zmc_picture(cr, s, x, y, cote);
		return;
	}
	char lettres[16];
	struct zc_couleur c;
	if (!zc_initiales(lettres, sizeof(lettres), prenom, nom))
		zc_initiales(lettres, sizeof(lettres), affichage, "");
	zc_couleur_tirer(&c, zc_graine_texte(uid && uid[0] ? uid : affichage));
	zc_pastille(cr, lettres, &c, x, y, cote);
}

static void rangee_personne(cairo_t *cr, double y, const struct zct_ligne *l)
{
	char uid[24];
	snprintf(uid, sizeof(uid), "id:%lld", (long long)l->id);
	vignette(cr, MARGE, y + 3, 48, l->photo, uid, l->prenom, l->nom, l->affichage);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, l->affichage, FONT_SEMILIGHT, 22, MARGE + 60, y + 13, zmc.width - 2 * MARGE - 60);
}

/* ---- liste ------------------------------------------------------------------- */

static void dessiner_rangee(cairo_t *cr, int r)
{
	int v = ct.rangs[r];
	if (v >= 0) {
		rangee_personne(cr, 0, &ct.lignes[v]);
		return;
	}
	zmc_accent(cr);
	cairo_rectangle(cr, MARGE, 6, 42, 42);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	if (v == TETE_FAVORIS) {
		zmc_text_line(cr, "favourites", FONT_SEMILIGHT, 20, MARGE + 54, 14, zmc.width - 2 * MARGE - 54);
		/* une étoile dans le carré */
		cairo_move_to(cr, MARGE + 21, 14);
		for (int i = 1; i <= 10; i++) {
			double a = -M_PI / 2 + i * M_PI / 5, r2 = i % 2 ? 6.5 : 15;
			cairo_line_to(cr, MARGE + 21 + r2 * cos(a), 27 + 2 + r2 * sin(a));
		}
		cairo_close_path(cr);
		cairo_fill(cr);
		return;
	}
	char t[2] = { (char)(-1 - v), 0 };
	if (t[0] >= 'A' && t[0] <= 'Z')
		t[0] = (char)(t[0] + 32);
	zmc_text_raw(cr, t, FONT_SEMILIGHT, 26, MARGE + 6, 14, 0);
}

static bool toucher_rangee(int r, double x, double y, struct zmc_hit *hit)
{
	int v = ct.rangs[r];
	if (v >= 0) {
		*hit = (struct zmc_hit){ .x = 0, .y = 0, .w = zmc.width, .h = 54, .action = ACT_OUVRIR, .arg = v };
		return true;
	}
	if (v == TETE_FAVORIS || x < MARGE || x >= MARGE + 42 || y < 6 || y >= 48)
		return false;
	*hit = (struct zmc_hit){ .x = MARGE, .y = 6, .w = 42, .h = 42, .action = ACT_SAUTER };
	return true;
}

static bool est_tete(int r)
{
	return ct.rangs[r] < 0;
}

static int premiere_de(char lettre)
{
	for (int r = 0; r < ct.n_rangs; r++)
		if (ct.rangs[r] == -1 - lettre)
			return r;
	return -1;
}

static bool lettre_presente(int i)
{
	return premiere_de(LETTRES[i]) >= 0;
}

/* La base était abîmée : mise de côté, refaite ; on le dit une fois. */
static double note_abimee(cairo_t *cr, double y)
{
	char nom[96];
	if (!zct_base_abimee(ct.t, nom, sizeof(nom)))
		return y;
	zmc_accent(cr);
	double h = zmc_text(cr, "The contacts file was damaged. It was set aside and rebuilt from the earlier files. Tap to close.",
		FONT_REGULAR, 14, MARGE, y, zmc.width - 2 * MARGE);
	zmc_add_hit(0, y - 4, zmc.width, h + 8, ACT_ABIMEE_VUE, 0);
	return y + h + 14;
}

static double dessiner_liste(cairo_t *cr)
{
	double y = zmc_header(cr, "people");
	static const struct zc_cercle en_tete[] = {
		{ .picto = "ajouter", .etiquette = "new", .action = ACT_NOUVEAU },
		{ .picto = "chercher", .etiquette = "search", .action = ACT_CHERCHER },
		{ .picto = "actualiser", .etiquette = "google", .action = ACT_GOOGLE },
	};
	for (int i = 0; i < 3; i++)
		zc_cercle(cr, &en_tete[i], MARGE + ZC_CERCLE_D / 2 + i * 84, y + ZC_CERCLE_D / 2, ZC_CERCLE_D);
	y += ZC_RANGEE_H + 12;
	y = note_abimee(cr, y);
	if (ct.n_lignes == 0) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		return y + zmc_text(cr, "Nobody here yet.", FONT_REGULAR, 14, MARGE, y, zmc.width - 2 * MARGE) + 20;
	}
	struct zmc_list liste = {
		.count = ct.n_rangs, .row_h = LIGNE_H, .revision = ct.revision,
		.draw_row = dessiner_rangee, .row_hit = toucher_rangee, .is_head = est_tete,
		.pin_w = zmc.width, .pin_h = LIGNE_H,
	};
	double haut = y;
	y = zmc_list(cr, y, &liste);
	if (ct.menu_pour >= 0 && ct.menu_pour < ct.n_lignes) {
		static const char *const items[] = { "edit", "delete" };
		int r = 0;
		while (r < ct.n_rangs && ct.rangs[r] != ct.menu_pour)
			r++;
		zmc_menu(cr, haut + r * LIGNE_H + 50, items, 2, ACT_MENU, ACT_MENU_FERMER);
	}
	return y + 24;
}

/* ---- recherche ------------------------------------------------------------- */

static double dessiner_recherche(cairo_t *cr)
{
	double y = zmc_header(cr, "search");
	y = zmc_textbox(cr, y, "Name, nickname or number", ct.requete, true, ACT_REQUETE, 0) + 4;
	if (!ct.requete[0])
		return y;
	for (int i = 0; i < ct.n_trouves; i++) {
		rangee_personne(cr, y, &ct.trouves[i]);
		zmc_add_hit(0, y, zmc.width, 54, ACT_OUVRIR, 100000 + i);
		y += LIGNE_H;
	}
	if (!ct.n_trouves) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text(cr, "Nobody by that name.", FONT_REGULAR, 14, MARGE, y, zmc.width - 2 * MARGE) + 16;
	}
	return y + 24;
}

/* ---- fiche ------------------------------------------------------------------- */

const char *contacts_type_affiche(const char *type)
{
	if (!strcmp(type, "domicile"))
		return "home";
	if (!strcmp(type, "travail"))
		return "work";
	if (!strcmp(type, "autre"))
		return "other";
	return "mobile";
}

/* Le premier numéro à qui écrire un SMS : un mobile, sinon le premier. */
static int numero_sms(const struct zct_contact *c)
{
	for (int i = 0; i < c->n_numeros; i++)
		if (!strcmp(c->numeros[i].type, "mobile"))
			return i;
	return c->n_numeros ? 0 : -1;
}

/* En colonne (tablette), les lignes de la fiche sont dessinées ici : celles du
 * cœur (zmc_entry, zmc_field) prennent toute la largeur de la fenêtre. Au
 * téléphone, celles du cœur. */
static bool en_colonne;

static double ligne_action(cairo_t *cr, double x, double l, double y, const char *titre, const char *detail,
		int action, int arg)
{
	if (!en_colonne)
		return zmc_entry(cr, y, titre, detail, action, arg);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line(cr, titre, FONT_SEMILIGHT, 24, x, y + 6, l);
	cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	zmc_text_line_raw(cr, detail, FONT_REGULAR, 13.5, x, y + 40, l);
	zmc_add_hit(x, y, l, 64, action, arg);
	return y + 70;
}

static double ligne_champ(cairo_t *cr, double x, double l, double y, const char *legende, const char *valeur)
{
	if (!en_colonne)
		return zmc_field(cr, y, legende, valeur);
	cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	zmc_text_line(cr, legende, FONT_REGULAR, 13.5, x, y, l);
	cairo_set_source_rgb(cr, 1, 1, 1);
	return y + 22 + zmc_text_raw(cr, valeur, FONT_REGULAR, 16, x, y + 20, l) + 8;
}

static double fiche_dans(cairo_t *cr, double X, double l, double y, double bx, double bl)
{
	const struct zct_contact *c = &ct.fiche;
	if (!c->id)
		return y;
	/* le bandeau : la photo, sinon les initiales sur la couleur de la fiche */
	double bande = 150;
	cairo_surface_t *s = c->photo[0] ? photo_contact(ct.t, c->photo,
		(int)(bl * (zmc.scale > 0 ? zmc.scale : 1))) : NULL;
	if (s) {
		cairo_save(cr);
		cairo_rectangle(cr, bx, y, bl, bande);
		cairo_clip(cr);
		zmc_picture(cr, s, bx, y + bande / 2 - bl / 2, bl);
		cairo_restore(cr);
	} else {
		char lettres[16];
		struct zc_couleur col;
		if (!zc_initiales(lettres, sizeof(lettres), c->prenom, c->nom))
			zc_initiales(lettres, sizeof(lettres), c->affichage, "");
		char graine[24];
		snprintf(graine, sizeof(graine), "id:%lld", (long long)c->id);	/* la même que dans la liste */
		zc_couleur_tirer(&col, zc_graine_texte(graine));
		zc_monogramme(cr, lettres, &col, bx, y, bl, bande);
	}
	y += bande + 12;
	cairo_set_source_rgb(cr, 1, 1, 1);
	y += zmc_text_raw(cr, c->affichage, FONT_LIGHT, 28, X, y, l) + 4;
	char sous[200] = "";
	if (c->surnom[0])
		snprintf(sous, sizeof(sous), "« %s »", c->surnom);
	if (c->favori)
		snprintf(sous + strlen(sous), sizeof(sous) - strlen(sous), "%s★ %s", sous[0] ? " · " : "", ZT_("favourite"));
	if (sous[0]) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text_raw(cr, sous, FONT_REGULAR, 14, X, y, l) + 6;
	}
	y += 6;

	char titre[80];
	for (int i = 0; i < c->n_numeros; i++) {
		snprintf(titre, sizeof(titre), ZT_("call %s"), ZT_(contacts_type_affiche(c->numeros[i].type)));
		y = ligne_action(cr, X, l, y, titre, c->numeros[i].numero, ACT_APPELER, i);
	}
	int sms = numero_sms(c);
	if (sms >= 0)
		y = ligne_action(cr, X, l, y, "send a text", c->numeros[sms].numero, ACT_SMS, sms);
	for (int i = 0; i < c->n_courriels; i++)
		y = ligne_action(cr, X, l, y, "write an e-mail", c->courriels[i].adresse, ACT_COURRIEL, i);
	for (int i = 0; i < c->n_adresses; i++)
		y = ligne_champ(cr, X, l, y + 4, "address", c->adresses[i].libre[0] ? c->adresses[i].libre : c->adresses[i].ville);
	if (c->n_numeros) {
		int rang = zct_rapide_rang_de(ct.t, c->numeros[0].id);
		char detail[120];
		if (rang >= 2 && rang <= 9)
			snprintf(detail, sizeof(detail), ZT_("key %d of Phone's keypad"), rang);
		else if (rang)
			snprintf(detail, sizeof(detail), ZT_("tile %d in Phone"), rang);
		else
			snprintf(detail, sizeof(detail), "%s", ZT_("none: tap to give one"));
		y = ligne_action(cr, X, l, y, "quick call", detail, ACT_RAPIDE, rang);
	}
	if (!c->n_numeros && !c->n_courriels) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text(cr, "No number.", FONT_REGULAR, 14, X, y, l) + 16;
	}
	if (c->note[0])
		y = ligne_champ(cr, X, l, y + 4, "Note", c->note);
	if (!strcmp(c->source, "google"))
		y = ligne_champ(cr, X, l, y + 4, "From Google", "Changes made here stay on this phone.");
	if (ct.note[0]) {
		zmc_accent(cr);
		y += zmc_text_raw(cr, ct.note, FONT_REGULAR, 13.5, X, y, l) + 8;
	}
	return y + 24;
}

static void menu_fiche(cairo_t *cr)
{
	static const char *const lignes[] = { "delete", "tap again to delete" };
	struct zc_menu m = { .lignes = ct.confirmer ? &lignes[1] : &lignes[0], .n_lignes = 1,
		.action_ligne = ACT_MENU_FICHE, .action_fermer = ACT_MENU_FICHE_FERMER };
	if (ct.menu_fiche)
		zc_menu(cr, &m);	/* en dernier : il reprend toutes les zones */
}

static double dessiner_fiche(cairo_t *cr)
{
	double y = zmc_header(cr, "profile");
	if (!ct.fiche.id)
		return y;
	y = fiche_dans(cr, MARGE, zmc.width - 2 * MARGE, y, 0, zmc.width);
	menu_fiche(cr);
	return y;
}

/* ---- tablette : la liste à gauche, la fiche à droite ------------------------- *
 * La liste du cœur (zmc_list) colle ses lignes sur toute la largeur : en deux
 * volets, la colonne de gauche montre la liste par tranches qui tiennent dans
 * l'écran (lettres pour sauter, cercles pour la tranche d'avant ou d'après).
 * Une liste du cœur en colonne est demandée au shell 3. */

static int debut_large;		/* première rangée de la colonne de gauche */
static int n_visibles = 1;

bool contacts_large(void)
{
	struct zc_colonnes k;
	zc_colonnes(&k);
	return k.deux;
}

static double dessiner_large(cairo_t *cr)
{
	struct zc_colonnes k;
	zc_colonnes(&k);
	double y0 = zmc_header(cr, "people");
	static const struct zc_cercle en_tete[] = {
		{ .picto = "ajouter", .etiquette = "new", .action = ACT_NOUVEAU },
		{ .picto = "chercher", .etiquette = "search", .action = ACT_CHERCHER },
		{ .picto = "actualiser", .etiquette = "google", .action = ACT_GOOGLE },
	};
	for (int i = 0; i < 3; i++)
		zc_cercle(cr, &en_tete[i], k.x1 + MARGE + ZC_CERCLE_D / 2 + i * 84, y0 + ZC_CERCLE_D / 2, ZC_CERCLE_D);
	double y = y0 + ZC_RANGEE_H + 12;
	double bas = zmc.height - zmc.safe_bottom - ZC_RANGEE_H - 8;
	n_visibles = (int)((bas - y) / LIGNE_H);
	if (n_visibles < 1)
		n_visibles = 1;
	if (debut_large > ct.n_rangs - n_visibles)
		debut_large = ct.n_rangs - n_visibles;
	if (debut_large < 0)
		debut_large = 0;
	if (!ct.n_lignes) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text(cr, "Nobody here yet.", FONT_REGULAR, 14, k.x1 + MARGE, y, k.l1 - 2 * MARGE);
	}
	for (int r = debut_large; r < ct.n_rangs && r < debut_large + n_visibles; r++, y += LIGNE_H) {
		int v = ct.rangs[r];
		if (v >= 0) {
			const struct zct_ligne *l = &ct.lignes[v];
			char uid[24];
			snprintf(uid, sizeof(uid), "id:%lld", (long long)l->id);
			if (l->id == ct.fiche.id) {	/* celle qui est ouverte à droite */
				cairo_set_source_rgb(cr, 0.14, 0.14, 0.14);
				cairo_rectangle(cr, k.x1, y, k.l1, LIGNE_H - 2);
				cairo_fill(cr);
			}
			vignette(cr, k.x1 + MARGE, y + 3, 48, l->photo, uid, l->prenom, l->nom, l->affichage);
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_line_raw(cr, l->affichage, FONT_SEMILIGHT, 22, k.x1 + MARGE + 60, y + 13, k.l1 - 2 * MARGE - 60);
			zmc_add_hit(k.x1, y, k.l1, 54, ACT_OUVRIR, v);
			continue;
		}
		zmc_accent(cr);
		cairo_rectangle(cr, k.x1 + MARGE, y + 6, 42, 42);
		cairo_fill(cr);
		cairo_set_source_rgb(cr, 1, 1, 1);
		char t[8] = "★";
		if (v != TETE_FAVORIS) {
			t[0] = (char)(-1 - v);
			if (t[0] >= 'A' && t[0] <= 'Z')
				t[0] = (char)(t[0] + 32);
			t[1] = 0;
		}
		zmc_text_raw(cr, t, FONT_SEMILIGHT, 26, k.x1 + MARGE + 6, y + 14, 0);
		if (v != TETE_FAVORIS)
			zmc_add_hit(k.x1 + MARGE, y + 6, 42, 42, ACT_SAUTER, 0);
	}
	struct zc_cercle tranches[] = {
		{ .picto = "precedent", .action = ACT_TRANCHE, .arg = -1, .eteint = debut_large == 0 },
		{ .picto = "suivant", .action = ACT_TRANCHE, .arg = 1, .eteint = debut_large + n_visibles >= ct.n_rangs },
	};
	for (int i = 0; i < 2; i++)
		zc_cercle(cr, &tranches[i], k.x1 + MARGE + ZC_CERCLE_D / 2 + i * 64, bas + ZC_CERCLE_D / 2, ZC_CERCLE_D);
	/* le trait entre les deux volets */
	cairo_set_source_rgb(cr, 0.18, 0.18, 0.18);
	cairo_rectangle(cr, k.x2 - 9, y0, 1, zmc.height - y0 - zmc.safe_bottom);
	cairo_fill(cr);
	/* la fiche à droite : celle qu'on a touchée, sinon la première */
	if (!ct.fiche.id)
		for (int r = 0; r < ct.n_rangs; r++)
			if (ct.rangs[r] >= 0 && contacts_ouvrir_fiche(ct.lignes[ct.rangs[r]].id, P_LISTE))
				break;
	if (ct.fiche.id) {
		en_colonne = true;
		fiche_dans(cr, k.x2, k.l2 - MARGE, y0, k.x2, k.l2 - MARGE);
		en_colonne = false;
		struct zc_cercle c[] = {
			{ .picto = ct.fiche.favori ? "favori-plein" : "favori", .etiquette = "favourite", .action = ACT_FAVORI,
			  .actif = ct.fiche.favori },
			{ .picto = "modifier", .etiquette = "edit", .action = ACT_MODIFIER },
			{ .picto = "partager", .etiquette = "share", .action = ACT_EXPORTER },
			{ .picto = "plus", .etiquette = "more", .action = ACT_PLUS },
		};
		zc_cercles(cr, c, 4, k.x2 + k.l2 - MARGE, bas);
	}
	menu_fiche(cr);
	return zmc.height;
}

/* ---- Google : l'état que zrn-contacts-sync laisse ---------------------------- */

static void chemin_google(char *out, size_t n, const char *nom)
{
	const char *home = getenv("HOME");
	snprintf(out, n, "%s/.config/ztos/google-contacts%s%s", home ? home : "", nom ? "/" : "", nom ? nom : "");
}

static bool google_a(const char *nom)
{
	char p[500];
	chemin_google(p, sizeof(p), nom);
	return access(p, R_OK) == 0;
}

static double dessiner_google(cairo_t *cr)
{
	char p[500], ligne[200], etat[24] = "never", detail[140] = "", total[16] = "";
	double y = zmc_header(cr, "google");
	chemin_google(p, sizeof(p), "status");
	FILE *f = fopen(p, "r");
	while (f && fgets(ligne, sizeof(ligne), f)) {
		ligne[strcspn(ligne, "\n")] = 0;
		if (!strncmp(ligne, "state=", 6))
			snprintf(etat, sizeof(etat), "%.23s", ligne + 6);
		else if (!strncmp(ligne, "detail=", 7))
			snprintf(detail, sizeof(detail), "%.139s", ligne + 7);
		else if (!strncmp(ligne, "total=", 6))
			snprintf(total, sizeof(total), "%.15s", ligne + 6);
	}
	if (f)
		fclose(f);
	if (!google_a("client.json"))
		return zmc_field(cr, y, "Not set up", "This phone needs an OAuth client first. See CONTACTS-SYNC.md.") + 24;
	if (!google_a("token.json")) {
		y = zmc_field(cr, y, "Account", !strcmp(etat, "signing-in") ? "Finish signing in, in the browser." : "Not signed in.");
		return zmc_entry(cr, y + 4, "sign in", "opens the browser", ACT_CONNEXION, 0) + 24;
	}
	const char *mot = !strcmp(etat, "ok") ? "Up to date" : !strcmp(etat, "retry") ? "Will try again" :
		!strcmp(etat, "signed-out") ? "Sign in again" : !strcmp(etat, "error") ? "Failed" : "Not synced yet";
	y = zmc_field(cr, y, "Status", mot);
	if (strcmp(etat, "ok") && detail[0])
		y = zmc_field(cr, y + 4, "Why", detail);
	if (total[0]) {
		snprintf(ligne, sizeof(ligne), ZT_("%s people"), total);
		y = zmc_field(cr, y + 4, "From Google", ligne);
	}
	y = zmc_entry(cr, y + 4, "sync now", "every half hour otherwise", ACT_SYNCHRO, 0);
	y = zmc_entry(cr, y, "sign out", ct.confirmer ? "tap again: the people stay here" : "the people stay here",
		ACT_DECONNEXION, 0);
	return y + 24;
}

/* Le pied de la fiche (maquette : favori, modifier, partager, « … »), fixe en
 * bas pendant que la fiche défile (pied du cœur, correctif 0302). */
static double pied(cairo_t *cr, int page)
{
	/* menu « … » ouvert : pas de pied, le menu monte du bas sans être caché */
	if (page != P_FICHE || !ct.fiche.id || ct.menu_fiche || contacts_large())
		return 0;
	if (!cr)
		return ZC_RANGEE_H + 16;
	struct zc_cercle c[] = {
		{ .picto = ct.fiche.favori ? "favori-plein" : "favori", .etiquette = "favourite", .action = ACT_FAVORI,
		  .actif = ct.fiche.favori },
		{ .picto = "modifier", .etiquette = "edit", .action = ACT_MODIFIER },
		{ .picto = "partager", .etiquette = "share", .action = ACT_EXPORTER },
		{ .picto = "plus", .etiquette = "more", .action = ACT_PLUS },
	};
	zc_cercles(cr, c, 4, zmc.width - MARGE, 8);
	return ZC_RANGEE_H + 16;
}

static double rendre(cairo_t *cr, int page)
{
	switch (page) {
	case P_LISTE: return contacts_large() ? dessiner_large(cr) : dessiner_liste(cr);
	case P_FICHE: return contacts_large() ? dessiner_large(cr) : dessiner_fiche(cr);
	case P_MODIF: return edition_dessiner(cr);
	case P_RECHERCHE: return dessiner_recherche(cr);
	case P_GOOGLE: return dessiner_google(cr);
	}
	return 0;
}

/* ---- actions ----------------------------------------------------------------- */

static void lancer(const char *a, const char *b, const char *c)
{
	const char *argv[] = { a, b, c, NULL };
	if (!ct.rendu)
		zc_lancer(argv);
}

static void menu(int ligne)
{
	ct.menu_pour = ligne;
	zmc_list_freeze(ligne >= 0);
}

static void supprimer(int64_t id)
{
	photo_contact_retirer(ct.t, id);
	zct_contact_supprimer(ct.t, id);
	zmc_haptic("click");
	contacts_recharger();
}

static void exporter(void)
{
	char dossier[400], chemin[600], nom[120];
	const char *home = getenv("HOME");
	snprintf(dossier, sizeof(dossier), "%s/Documents", home ? home : "");
	mkdir(dossier, 0700);
	/* le nom affiché, sans ce qu'un nom de fichier ne prend pas */
	size_t o = 0;
	for (const char *p = ct.fiche.affichage; *p && o + 1 < sizeof(nom) - 5; p++)
		nom[o++] = (*p == '/' || *p == '\\' || (unsigned char)*p < 0x20) ? '_' : *p;
	nom[o] = 0;
	snprintf(chemin, sizeof(chemin), "%s/%s.vcf", dossier, nom[0] && nom[0] != '.' ? nom : "contact");
	if (zct_vcard_fichier(ct.t, chemin, ct.fiche.id) == 1)
		snprintf(ct.note, sizeof(ct.note), ZT_("Saved in Documents: %s.vcf"), nom);
	else
		snprintf(ct.note, sizeof(ct.note), "%s", ZT_("The vCard could not be written."));
}

static void appeler(const char *numero)
{
	if (zct_composable(numero))
		lancer("ztphone", "--call", numero);
}

void contacts_nouveau(const char *numero)
{
	edition_commencer(NULL, numero);
}

void contacts_activer(int action, int arg)
{
	struct zct_contact *c = &ct.fiche;
	if (action != ACT_SUPPRIMER && action != ACT_DECONNEXION && action != ACT_MENU_FICHE)
		ct.confirmer = false;
	if (action != ACT_PLUS && action != ACT_MENU_FICHE)
		ct.menu_fiche = false;
	if (action >= ACT_CHAMP && action <= ACT_ANNULER) {
		edition_activer(action, arg);
		return;
	}
	switch (action) {
	case ACT_OUVRIR: {
		const struct zct_ligne *l = arg >= 100000 ? (arg - 100000 < ct.n_trouves ? &ct.trouves[arg - 100000] : NULL) :
			(arg < ct.n_lignes ? &ct.lignes[arg] : NULL);
		if (l && contacts_ouvrir_fiche(l->id, zmc.page)) {
			if (zmc.page == P_RECHERCHE)
				zmc_keyboard(false);
			if (contacts_large() && zmc.page == P_LISTE)
				break;	/* à droite, dans la même page */
			zmc_go(P_FICHE, 1);
		}
		break;
	}
	case ACT_NOUVEAU:
		edition_commencer(NULL, NULL);
		zmc_go(P_MODIF, 1);
		zmc_keyboard(true);
		break;
	case ACT_CHERCHER:
		ct.requete[0] = 0;
		chercher();
		zmc_go(P_RECHERCHE, 1);
		zmc_keyboard(true);
		break;
	case ACT_REQUETE:
		zmc_keyboard(true);
		break;
	case ACT_GOOGLE:
		zmc_go(P_GOOGLE, 1);
		break;
	case ACT_SAUTER:
		zmc_letter_board(lettre_presente, ACT_LETTRE);
		break;
	case ACT_LETTRE: {
		int r = premiere_de(LETTRES[arg]);
		if (contacts_large())
			debut_large = r > 0 ? r : 0;
		zmc_list_show(P_LISTE, r > 0 ? r : 0);
		zmc_board_close();
		break;
	}
	case ACT_MENU: {
		int ligne = ct.menu_pour;
		menu(-1);
		if (ligne < 0 || ligne >= ct.n_lignes)
			break;
		int64_t id = ct.lignes[ligne].id;
		if (arg == 0 && contacts_ouvrir_fiche(id, P_LISTE)) {
			edition_commencer(&ct.fiche, NULL);
			zmc_go(P_MODIF, 1);
			zmc_keyboard(true);
		} else if (arg == 1) {
			supprimer(id);
		}
		break;
	}
	case ACT_MENU_FERMER:
		menu(-1);
		break;
	case ACT_APPELER:
		if (arg >= 0 && arg < c->n_numeros)
			appeler(c->numeros[arg].numero);
		break;
	case ACT_SMS:
		if (arg >= 0 && arg < c->n_numeros && zct_composable(c->numeros[arg].numero))
			lancer("ztmessages", c->numeros[arg].numero, NULL);
		break;
	case ACT_COURRIEL:
		if (arg >= 0 && arg < c->n_courriels) {
			char url[200];
			snprintf(url, sizeof(url), "mailto:%s", c->courriels[arg].adresse);
			if (!strpbrk(c->courriels[arg].adresse, " \"'<>\\"))
				lancer("xdg-open", url, NULL);
		}
		break;
	case ACT_RAPIDE:
		if (c->n_numeros && !arg) {
			int rang = zct_rapide_poser(ct.t, 0, c->numeros[0].id, NULL);
			if (rang > 0)
				zmc_haptic("click");
		}
		break;
	case ACT_FAVORI:
		if (zct_contact_favori(ct.t, c->id, !c->favori) == ZCT_OK) {
			c->favori = !c->favori;
			contacts_recharger();
		}
		break;
	case ACT_EXPORTER:
		exporter();
		break;
	case ACT_ABIMEE_VUE:
		zct_base_abimee_vue(ct.t);
		break;
	case ACT_TRANCHE:
		debut_large += arg * n_visibles;
		if (debut_large < 0)
			debut_large = 0;
		break;
	case ACT_PLUS:
		ct.menu_fiche = true;
		break;
	case ACT_MENU_FICHE:
		if (!ct.confirmer) {
			ct.confirmer = true;	/* deux fois : une pour demander, une pour le faire */
			break;
		}
		ct.menu_fiche = false;
		contacts_activer(ACT_SUPPRIMER, 1);
		break;
	case ACT_MENU_FICHE_FERMER:
		ct.menu_fiche = false;
		break;
	case ACT_MODIFIER:
		edition_commencer(c, NULL);
		zmc_go(P_MODIF, 1);
		zmc_keyboard(true);
		break;
	case ACT_SUPPRIMER:
		if (arg == 1)
			ct.confirmer = true;
		if (!ct.confirmer) {
			ct.confirmer = true;	/* deux fois : une pour demander, une pour le faire */
			break;
		}
		ct.confirmer = false;
		supprimer(c->id);
		zct_contact_liberer(c);
		memset(c, 0, sizeof(*c));
		zmc_go(P_LISTE, -1);
		break;
	case ACT_SYNCHRO:
		lancer("zrn-contacts-sync", "once", NULL);
		break;
	case ACT_CONNEXION:
		lancer("zrn-contacts-sync", "signin", "--browser");
		break;
	case ACT_DECONNEXION:
		if (!ct.confirmer) {
			ct.confirmer = true;
			break;
		}
		ct.confirmer = false;
		lancer("zrn-contacts-sync", "signout", NULL);
		break;
	}
}

static bool tenir(int action, int arg)
{
	if (zmc.page == P_LISTE && action == ACT_OUVRIR && ct.menu_pour < 0) {
		menu(arg);
		return true;
	}
	return false;
}

/* Un caractère UTF-8 entier de moins. */
static void reculer(char *s)
{
	size_t n = strlen(s);
	while (n > 0 && ((unsigned char)s[n - 1] & 0xc0) == 0x80)
		n--;
	s[n > 0 ? n - 1 : 0] = 0;
}

void contacts_taper(const char *typed)
{
	if (zmc.page == P_MODIF) {
		edition_taper(typed);
		return;
	}
	if (zmc.page != P_RECHERCHE)
		return;
	if (typed[0] == '\b')
		reculer(ct.requete);
	else if (typed[0] == '\n')
		zmc_keyboard(false);
	else if (strlen(ct.requete) + strlen(typed) < sizeof(ct.requete))
		strcat(ct.requete, typed);
	chercher();
}

static bool retour(void)
{
	if (ct.menu_pour >= 0) {
		menu(-1);
		zmc_redraw();
		return true;
	}
	if (ct.menu_fiche) {
		ct.menu_fiche = false;
		zmc_redraw();
		return true;
	}
	ct.confirmer = false;
	switch (zmc.page) {
	case P_MODIF:
		ct.focus = -1;
		zmc_keyboard(false);
		zmc_go(ct.brouillon.id && ct.fiche.id ? P_FICHE : P_LISTE, -1);
		return true;
	case P_FICHE:
		zmc_go(ct.fiche_depuis == P_RECHERCHE ? P_RECHERCHE : P_LISTE, -1);
		if (ct.fiche_depuis == P_RECHERCHE)
			zmc_keyboard(true);
		return true;
	case P_GOOGLE:
	case P_RECHERCHE:
		zmc_keyboard(false);
		zmc_go(P_LISTE, -1);
		return true;
	}
	return false;
}

/* ---- suivre la base et Google, sans minuterie --------------------------------- */

static int fd_google = -1;

static void base_change(int fd, void *data)
{
	(void)fd;
	(void)data;
	int ev = zct_evenements(ct.t);
	if (ev & ZCT_EV_DEPOT)
		zct_ranger(ct.t, NULL);
	if (!(ev & ZCT_EV_BASE) || zmc.page == P_MODIF || ct.menu_pour >= 0)
		return;
	photo_contact_oublier();
	contacts_recharger();
	if (ct.fiche.id && !contacts_ouvrir_fiche(ct.fiche.id, ct.fiche_depuis) && zmc.page == P_FICHE) {
		zmc_go(P_LISTE, -1);	/* supprimée ailleurs */
		return;
	}
	if (zmc.page == P_RECHERCHE)
		chercher();
	zmc_board_redraw();
	zmc_redraw();
}

static void google_change(int fd, void *data)
{
	char t[1024];
	(void)data;
	while (read(fd, t, sizeof(t)) > 0) {
	}
	if (zmc.page == P_GOOGLE)
		zmc_redraw();
}

void contacts_suivre(void)
{
	char p[500];
	if (zct_fd(ct.t) >= 0)
		zmc_watch_fd(zct_fd(ct.t), base_change, NULL);
	chemin_google(p, sizeof(p), NULL);
	fd_google = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	if (fd_google >= 0 && inotify_add_watch(fd_google, p, IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE | IN_DELETE) >= 0)
		zmc_watch_fd(fd_google, google_change, NULL);
}

bool contacts_init(const char *dossier)
{
	struct zct_options o = { .dossier = dossier };
	zc_init("telephonie");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
	int rc = zct_ouvrir(&ct.t, &o);
	if (rc != ZCT_OK && rc != ZCT_TROP_RECENTE)
		return false;
	contacts_recharger();
	return true;
}

const struct zmc_app contacts_appli = {
	.app_id = "ztcontacts", .title = "People", .caps = "PEOPLE",
	.footer = pied,
	.render = rendre, .activate = contacts_activer, .back = retour, .text = contacts_taper, .hold = tenir,
	.safe_area = true,
};
