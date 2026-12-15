// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages : les pages de Messages.
 *
 *   conversations	la plus récente en haut : pastille (initiales sur la
 *			couleur stable de la personne, « # » pour un numéro
 *			inconnu), nom, heure, dernière ligne ou brouillon.
 *			Appui long : supprimer. Pied : nouveau, rechercher,
 *			sélectionner (puis supprimer, annuler).
 *   une conversation	ce qu'ils ont écrit à gauche dans la couleur d'accent,
 *			ce qui a été envoyé à droite, l'heure et l'état dessous ;
 *			« messages précédents » en haut tant qu'il en reste.
 *			Pied : la case (elle grandit jusqu'à quatre lignes),
 *			envoyer, appeler, « ... » (supprimer la conversation).
 *   nouveau		à qui (un numéro, ou un nom proposé pendant la frappe),
 *			le message, envoyer.
 *   recherche		les conversations dont le nom contient les mots, puis
 *			les messages qui les contiennent (plein texte, sans
 *			accents), les plus récents d'abord.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Le dessin reprend l'apparence de ztmessages.c (beyondx b05e159 et nos
 * correctifs : bulles, case qui grandit, compte des parties, renvoi d'un
 * message en échec) ; le code est neuf, sur les données de zct et le pied
 * fixe du cœur (0302).
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "messages.h"

enum action {
	ACT_OUVRIR = 1,		/* arg : rang dans la liste */
	ACT_NOUVEAU,
	ACT_CHERCHER,
	ACT_CHOISIR,		/* mode sélection */
	ACT_SUPPRIMER_CHOIX,
	ACT_CASE,		/* arg : 0 le message, 1 le destinataire, 2 la recherche */
	ACT_ENVOYER,
	ACT_APPELER,
	ACT_PLUS_OPTIONS,	/* « ... » */
	ACT_OPTION,		/* la ligne sous « ... » */
	ACT_PROPOSE,		/* arg : rang d'une personne proposée */
	ACT_PRECEDENTS,
	ACT_RENVOYER,		/* arg : rang de la bulle */
	ACT_MENU,
	ACT_MENU_FERMER,
	ACT_TROUVE,		/* arg : rang d'un résultat */
	ACT_FIL_TROUVE,		/* arg : rang d'une conversation trouvée */
	ACT_PLUS_RESULTATS,
	ACT_DEPLIER,		/* arg : rang d'une bulle trop longue */
};

#define CASE_TAILLE	16
#define CASE_MAX	104
#define LIGNE_FIL	76

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

/* ---- état de l'écran -------------------------------------------------------- */

static char brouillon[MSG_TEXTE_MAX + 8];	/* la case du fil ou du nouveau message */
static char destinataire[64];
static char tape_recherche[200];
static int focus = -1;			/* 0 la case, 1 le destinataire, 2 la recherche */
static char note[120];
static bool options;			/* la ligne sous « ... » */
static bool choisir;			/* mode sélection de la liste */
static bool *choisis;
static int n_choisis;
static int menu_pour = -1;
static double case_h = 44;
static bool rendu;			/* --render : pas de clavier, pas d'écriture du brouillon */
static char nom_fil[200], adresse_fil[64];

/* les propositions de la page « nouveau » */
struct propose { char nom[200], numero[48]; };
static struct propose proposes[5];
static int n_proposes;

/* les résultats de la recherche */
static struct msg_trouve *trouves;
static int n_trouves, cap_trouves;
static bool trouves_fin;
static int fils_trouves[5], n_fils_trouves;

int64_t messages_fil_ouvert(void) { return msg.fil; }

/* ---- la mise en page : une colonne au téléphone, deux à 600 points et plus -- */

/* Au téléphone, la liste et le fil prennent chacun toute la largeur, sur deux
 * pages. À partir de 600 points (zc-forme, shell 3) : la liste à gauche, le
 * fil ouvert à droite, sur la même page (P_FILS ou P_FIL, les deux dessinent
 * pareil). col_g, col_l : la colonne du fil ; liste_l : la largeur de la
 * liste. Recalculés à chaque dessin (la fenêtre peut changer de taille). */
static struct zc_colonnes cols;
static double col_g, col_l, liste_l;

static void mise_en_page(void) {
	zc_colonnes(&cols);
	if (zmc.width <= 0) cols.deux = false;
	if (cols.deux) {
		liste_l = cols.l1;
		col_g = cols.x2;
		col_l = cols.l2;
	} else {
		liste_l = zmc.width;
		col_g = 0;
		col_l = zmc.width;
	}
}

static bool deux_colonnes(void) { return cols.deux; }
/* La page où un fil se montre : la sienne au téléphone, la liste sur tablette. */
static int page_fil(void) { return deux_colonnes() ? P_FILS : P_FIL; }
/* Le fil ouvert est à l'écran (sa page, ou la colonne de droite). */
static bool fil_visible(void) {
	return msg.fil && (zmc.page == P_FIL || (zmc.page == P_FILS && deux_colonnes()));
}

/* ---- petits outils ---------------------------------------------------------- */

/* L'heure d'un message, comme le reste de ztMETRO (config : 12 ou 24 h, ordre de la date). */
static void quand_texte(long quand, char *out, size_t n) {
	time_t a = (time_t)quand, now = time(NULL);
	struct tm t, m;
	localtime_r(&a, &t);
	localtime_r(&now, &m);
	if (t.tm_year == m.tm_year && t.tm_yday == m.tm_yday) {
		zt_time(out, n, &t, 1);
	} else if (now - a < 6 * 86400 && now >= a) {
		size_t j = zt_strftime(out, n, "%a ", &t);
		if (j < n) zt_time(out + j, n - j, &t, 1);
	} else {
		zt_date(out, n, &t, now - a > 300 * 86400);
	}
}

static void texte_hauteur_mesure(cairo_t *cr, const char *s, const char *police, double taille,
		double largeur, double *h) {
	cairo_save(cr);
	cairo_set_source_rgba(cr, 0, 0, 0, 0);
	*h = zmc_text_raw(cr, s, police, taille, 0, -10000, largeur);
	cairo_restore(cr);
}

static const char *case_texte(void) {
	static char vu[MSG_TEXTE_MAX + 16];
	snprintf(vu, sizeof(vu), "%s%s", brouillon, focus == 0 ? "|" : "");
	return vu;
}

static void case_mesurer(void) {
	if (zmc.width <= 0) return;
	mise_en_page();
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_A8, 1, 1);
	cairo_t *cr = cairo_create(s);
	double h;
	texte_hauteur_mesure(cr, case_texte(), FONT_REGULAR, CASE_TAILLE, col_l - 2 * ZMC_MARGIN - 20, &h);
	case_h = brouillon[0] ? fmin(fmax(h + 22, 44), CASE_MAX) : 44;
	cairo_destroy(cr);
	cairo_surface_destroy(s);
}

static void pastille(cairo_t *cr, const struct msg_fil *f, double x, double y, double cote) {
	struct zc_couleur c;
	zc_couleur_tirer(&c, f->graine);
	zc_pastille(cr, f->lettres[0] ? f->lettres : "#", &c, x, y, cote);
}

/* ---- la liste des conversations ------------------------------------------------ */

static void ligne_fil(cairo_t *cr, int rang) {
	if (rang < 0 || rang >= msg.n_fils) return;
	if (liste_l <= 0) liste_l = zmc.width;	/* une ligne dessinée avant toute page */
	const struct msg_fil *f = &msg.fils[rang];
	const double tuile = 56, gauche = ZMC_MARGIN + tuile + 12, haut = 8;
	char quand[40], apercu[260];
	quand_texte(f->dernier, quand, sizeof(quand));
	double lq = zmc_text_width(quand, FONT_REGULAR, 12.5);
	bool non_lu = f->non_lus > 0 && !f->brouillon;
	if (choisir) {
		bool c = rang < n_choisis && choisis[rang];
		if (c) zmc_accent(cr); else cairo_set_source_rgb(cr, 1, 1, 1);
		cairo_set_line_width(cr, 2);
		cairo_rectangle(cr, ZMC_MARGIN + 14, haut + 14, 28, 28);
		if (c) cairo_fill(cr); else cairo_stroke(cr);
	} else {
		pastille(cr, f, ZMC_MARGIN, haut, tuile);
	}
	cairo_new_path(cr);
	if (non_lu) zmc_accent(cr); else cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, f->nom, non_lu ? FONT_SEMIBOLD : FONT_SEMILIGHT, 24, gauche, haut - 3,
		liste_l - gauche - ZMC_MARGIN - lq - 10);
	cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	zmc_text(cr, quand, FONT_REGULAR, 12.5, liste_l - ZMC_MARGIN - lq, haut + 8, 0);
	const char *avant = f->brouillon ? ZT_("draft: ") : !strcmp(f->etat, "echec") ? ZT_("not sent: ") :
		!strcmp(f->etat, "recu") || !f->etat[0] ? "" : ZT_("you: ");
	char phrase[300];
	long octets;
	const char *dit = msg_special_phrase(msg_special(f->apercu, &octets), octets, phrase, sizeof(phrase));
	snprintf(apercu, sizeof(apercu), "%s%s", avant, dit ? dit : f->apercu);
	if (f->brouillon || !strcmp(f->etat, "echec")) zmc_accent(cr);
	else if (non_lu) cairo_set_source_rgb(cr, 1, 1, 1);
	else cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	zmc_text_line_raw(cr, apercu, FONT_REGULAR, 14, gauche, haut + 30, liste_l - gauche - ZMC_MARGIN);
	if (non_lu && f->non_lus > 1) {
		char n[16];
		snprintf(n, sizeof(n), "%d", f->non_lus);
		double ln = zmc_text_width_raw(n, FONT_SEMIBOLD, 11);
		zmc_accent(cr);
		cairo_rectangle(cr, ZMC_MARGIN + tuile - ln - 8, haut + tuile - 18, ln + 8, 18);
		cairo_fill(cr);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_raw(cr, n, FONT_SEMIBOLD, 11, ZMC_MARGIN + tuile - ln - 4, haut + tuile - 17, 0);
	}
}

static bool ligne_fil_touche(int rang, double x, double y, struct zmc_hit *h) {
	(void)x;
	(void)y;
	if (rang < 0 || rang >= msg.n_fils) return false;
	h->x = 0;
	h->y = 0;
	h->w = zmc.width;
	h->h = LIGNE_FIL - 8;
	h->action = ACT_OUVRIR;
	h->arg = rang;
	return true;
}

static uint64_t revision_liste = 1;

static double dessiner_fils(cairo_t *cr) {
	double y = zmc_header(cr, "threads");
	if (msg.lecture_seule) {
		zmc_accent(cr);
		y += zmc_text(cr, "The message base is newer than this app: nothing is written.", FONT_REGULAR,
			13, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	}
	if (!msg.t) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		return y + zmc_text(cr, "Messages cannot open its base.", FONT_REGULAR, 14, ZMC_MARGIN, y,
			zmc.width - 2 * ZMC_MARGIN) + 20;
	}
	if (msg.n_fils == 0) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		return y + zmc_text(cr, "No messages.", FONT_REGULAR, 14, ZMC_MARGIN, y,
			zmc.width - 2 * ZMC_MARGIN) + 20;
	}
	struct zmc_list l = {
		.count = msg.n_fils, .row_h = LIGNE_FIL, .revision = revision_liste,
		.draw_row = ligne_fil, .row_hit = ligne_fil_touche,
	};
	y = zmc_list(cr, y, &l);
	if (menu_pour >= 0 && menu_pour < msg.n_fils) {
		static const char *const lignes[] = { "delete" };
		const struct zc_menu m = { .lignes = lignes, .n_lignes = 1,
			.action_ligne = ACT_MENU, .action_fermer = ACT_MENU_FERMER };
		zc_menu(cr, &m);
	}
	return y + 12;
}

/* ---- une conversation ---------------------------------------------------------- */

/* Une bulle ne met en page que BULLE_MAX octets : un SMS concaténé peut en
 * faire 39 000 (255 parties), et le mesurer en entier à chaque dessin figeait
 * le fil plusieurs secondes (revue du shell 15, M1). Le reste se lit d'un
 * toucher sur la bulle (une à la fois). */
#define BULLE_MAX 4000
static int64_t bulle_depliee;

/* Le texte à mettre en page pour cette bulle ; *coupe : vrai s'il est raccourci. */
static const char *bulle_texte(const struct msg_bulle *b, bool *coupe) {
	static char court[BULLE_MAX + 120];
	static char phrase[300];
	size_t l = strlen(b->texte);
	*coupe = false;
	/* un message de données ou illisible : une phrase, jamais ses octets */
	long octets;
	enum msg_special s = msg_special(b->texte, &octets);
	if (msg_special_phrase(s, octets, phrase, sizeof(phrase))) return phrase;
	if (s == MSG_INCOMPLET && l <= BULLE_MAX) {
		snprintf(court, sizeof(court), "%s\n%s", b->texte, ZT_("(some parts of this message never arrived)"));
		return court;
	}
	if (l <= BULLE_MAX || b->id == bulle_depliee) return b->texte;
	size_t c = BULLE_MAX;
	while (c > 0 && ((unsigned char)b->texte[c] & 0xc0) == 0x80) c--;
	char reste[96];
	snprintf(reste, sizeof(reste), ZT_("… (%zu more bytes: tap to read all)"), l - c);
	snprintf(court, sizeof(court), "%.*s%s", (int)c, b->texte, reste);
	*coupe = true;
	return court;
}

static void bulle_taille(cairo_t *cr, const struct msg_bulle *b, char *tampon, size_t n, double *l, double *h) {
	const double plus = col_l * 0.78, marge = 10;
	char quand[40];
	quand_texte(b->quand, quand, sizeof(quand));
	snprintf(tampon, n, "%s%s", quand, !strcmp(b->etat, "attente") ? ZT_("  sending...") :
		!strcmp(b->etat, "echec") ? ZT_("  not sent, tap to try again") : "");
	double w = plus, lt = zmc_text_width(tampon, FONT_REGULAR, 11.5) + 2 * marge;
	bool coupe;
	const char *texte = bulle_texte(b, &coupe);
	if (!strchr(texte, '\n') && strlen(texte) < 400) {
		double une = zmc_text_width_raw(texte, FONT_REGULAR, 15) + 2 * marge + 2;
		if (une < plus) w = fmax(une, fmax(lt, 64));
	}
	w = fmin(fmax(w, lt), col_l - 2 * ZMC_MARGIN);
	double th;
	texte_hauteur_mesure(cr, texte, FONT_REGULAR, 15, w - 2 * marge, &th);
	*l = w;
	*h = th + 2 * marge + 17;
}

static void bulle(cairo_t *cr, const struct msg_bulle *b, double x, double y, double w, double h, const char *tampon) {
	const double marge = 10;
	bool pointille = zmc.style == ZMC_STYLE_DOTMATRIX;
	enum msg_special s = b->recu ? msg_special(b->texte, NULL) : MSG_TEXTE;
	if ((s == MSG_DONNEES || s == MSG_ILLISIBLE) && !pointille) {
		cairo_set_source_rgb(cr, 0.25, 0.25, 0.25);	/* le système parle : gris, pas la couleur des gens */
	} else if (b->recu || pointille) {
		if (b->recu) zmc_accent(cr); else cairo_set_source_rgb(cr, 1, 1, 1);
	} else {
		zmc_set_rgb(cr, (zmc.accent & 0xfefefe) >> 1);
	}
	cairo_new_path(cr);
	if (b->recu) {
		cairo_move_to(cr, x, y + 8);
		cairo_line_to(cr, x, y);
		cairo_line_to(cr, x + 12, y + 8);
	} else {
		cairo_move_to(cr, x + w, y + 8 + h);
		cairo_line_to(cr, x + w, y + 16 + h);
		cairo_line_to(cr, x + w - 12, y + 8 + h);
	}
	cairo_close_path(cr);
	cairo_fill(cr);
	cairo_rectangle(cr, x, y + 8, w, h);
	if (pointille) {
		cairo_set_line_width(cr, 1);
		cairo_stroke(cr);
	} else {
		cairo_fill(cr);
	}
	cairo_new_path(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	bool coupe;
	double pris = zmc_text_raw(cr, bulle_texte(b, &coupe), FONT_REGULAR, 15, x + marge, y + 8 + marge, w - 2 * marge);
	cairo_new_path(cr);
	double lt = zmc_text_width(tampon, FONT_REGULAR, 11.5);
	if (!strcmp(b->etat, "echec")) cairo_set_source_rgb(cr, 1, 1, 1);
	else cairo_set_source_rgb(cr, 0.82, 0.82, 0.82);
	/* (tampon est déjà dans la langue : zmc_text_raw pour ne pas le chercher deux fois) */
	zmc_text_raw(cr, tampon, FONT_REGULAR, 11.5, b->recu ? x + marge : x + w - marge - lt, y + 8 + marge + pris + 3, 0);
}

static double pied_hauteur(int page);

/* Les bulles du fil ouvert dans la colonne col_g, col_l, à partir de y ;
 * `poser` : une conversation courte se pose sur la case (téléphone). */
static double bulles_fil(cairo_t *cr, double y, bool poser) {
	if (!msg.debut_atteint && msg.n_bulles) {
		cairo_set_source_rgb(cr, 1, 1, 1);
		y = zmc_button(cr, col_g + ZMC_MARGIN, y, col_l - 2 * ZMC_MARGIN, "earlier messages", ACT_PRECEDENTS, 0) + 12;
	}
	double total = 0;
	char tampon[120];
	for (int i = 0; i < msg.n_bulles; i++) {
		double w, h;
		bulle_taille(cr, &msg.bulles[i], tampon, sizeof(tampon), &w, &h);
		total += h + (msg.bulles[i].recu ? 18 : 26);
	}
	if (poser && !msg.cible) y = fmax(y, zmc.height - pied_hauteur(P_FIL) - zmc.safe_bottom - total - 4);
	for (int i = 0; i < msg.n_bulles; i++) {
		const struct msg_bulle *b = &msg.bulles[i];
		double w, h;
		bulle_taille(cr, b, tampon, sizeof(tampon), &w, &h);
		double x = b->recu ? col_g + ZMC_MARGIN : col_g + col_l - ZMC_MARGIN - w;
		bulle(cr, b, x, y, w, h, tampon);
		if (msg.cible && b->id == msg.cible) {
			/* le message trouvé par la recherche : un cadre blanc */
			cairo_set_source_rgb(cr, 1, 1, 1);
			cairo_set_line_width(cr, 2);
			cairo_rectangle(cr, x - 3, y + 5, w + 6, h + 6);
			cairo_stroke(cr);
		}
		bool coupe;
		bulle_texte(b, &coupe);
		if (!b->recu && !strcmp(b->etat, "echec") && !rendu) zmc_add_hit(x, y + 8, w, h, ACT_RENVOYER, i);
		else if (coupe) zmc_add_hit(x, y + 8, w, h, ACT_DEPLIER, i);
		y += h + (b->recu ? 18 : 26);
	}
	return y + 8;
}

static double dessiner_fil(cairo_t *cr) {
	double y = zmc_header(cr, "");
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, nom_fil, FONT_SEMILIGHT, 28, ZMC_MARGIN, 46, zmc.width - 2 * ZMC_MARGIN);
	cairo_new_path(cr);
	return bulles_fil(cr, y, true);
}

/* Tablette : la liste à gauche (toutes les lignes, sans zmc_list, qui prend
 * toute la largeur), le fil ouvert à droite, sous son nom. La page défile d'un
 * seul bloc (le cœur n'a qu'un défilement par page). */
static double dessiner_deux(cairo_t *cr) {
	double y = zmc_header(cr, "threads");
	if (!msg.t || msg.n_fils == 0) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		return y + zmc_text(cr, msg.t ? "No messages." : "Messages cannot open its base.", FONT_REGULAR, 14,
			ZMC_MARGIN, y, liste_l - 2 * ZMC_MARGIN) + 20;
	}
	double haut = y, yl = y;
	for (int i = 0; i < msg.n_fils; i++) {
		if (msg.fils[i].id == msg.fil) {
			cairo_set_source_rgb(cr, 0.13, 0.13, 0.13);
			cairo_rectangle(cr, 0, yl, liste_l, LIGNE_FIL);
			cairo_fill(cr);
		}
		cairo_save(cr);
		cairo_translate(cr, 0, yl);
		ligne_fil(cr, i);
		cairo_restore(cr);
		cairo_new_path(cr);
		zmc_add_hit(0, yl, liste_l, LIGNE_FIL - 8, ACT_OUVRIR, i);
		yl += LIGNE_FIL;
	}
	/* le filet entre les colonnes */
	cairo_set_source_rgb(cr, 0.2, 0.2, 0.2);
	cairo_rectangle(cr, liste_l, haut, 1, fmax(yl, zmc.height) - haut);
	cairo_fill(cr);
	double yf = haut;
	if (msg.fil) {
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_line_raw(cr, nom_fil, FONT_SEMILIGHT, 28, col_g + ZMC_MARGIN, haut - 6, col_l - 2 * ZMC_MARGIN);
		cairo_new_path(cr);
		yf = bulles_fil(cr, haut + 46, false);
	} else {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		yf += zmc_text(cr, "Choose a conversation.", FONT_REGULAR, 16, col_g + ZMC_MARGIN, haut + 8,
			col_l - 2 * ZMC_MARGIN) + 20;
	}
	if (menu_pour >= 0 && menu_pour < msg.n_fils) {
		static const char *const lignes[] = { "delete" };
		const struct zc_menu m = { .lignes = lignes, .n_lignes = 1,
			.action_ligne = ACT_MENU, .action_fermer = ACT_MENU_FERMER };
		zc_menu(cr, &m);
	}
	return fmax(yl + 12, yf);
}

/* ---- nouveau, recherche ---------------------------------------------------------- */

static bool propose_recu(const struct zct_ligne *l, void *arg) {
	(void)arg;
	if (!l->numero[0] || n_proposes >= 5) return n_proposes < 5;
	snprintf(proposes[n_proposes].nom, sizeof(proposes[0].nom), "%s", l->affichage);
	snprintf(proposes[n_proposes].numero, sizeof(proposes[0].numero), "%s", l->numero);
	n_proposes++;
	return true;
}

static void proposer(void) {
	n_proposes = 0;
	if (!msg.t || !destinataire[0] || focus != 1) return;
	zct_contact_lister(msg.t, destinataire, 0, 0, 20, propose_recu, NULL);
}

static double dessiner_nouveau(cairo_t *cr) {
	double y = zmc_header(cr, "new");
	y = zmc_textbox(cr, y, "To: a number, or a name from People", destinataire, focus == 1, ACT_CASE, 1);
	for (int i = 0; i < n_proposes; i++) y = zmc_entry(cr, y, proposes[i].nom, proposes[i].numero, ACT_PROPOSE, i);
	return y + 20;
}

static bool trouve_recu(const struct msg_trouve *r, void *arg) {
	(void)arg;
	if (n_trouves == cap_trouves) {
		int cap = cap_trouves ? 2 * cap_trouves : 64;
		struct msg_trouve *n = realloc(trouves, (size_t)cap * sizeof(*n));
		if (!n) return false;
		trouves = n;
		cap_trouves = cap;
	}
	trouves[n_trouves++] = *r;
	return true;
}

#define TRANCHE_TROUVES 60

static void chercher(bool suite) {
	if (!suite) {
		n_trouves = 0;
		n_fils_trouves = 0;
		trouves_fin = false;
		char plie[200], cherche[200];
		zc_plier(cherche, sizeof(cherche), tape_recherche);
		if (cherche[0]) {
			for (int i = 0; i < msg.n_fils && n_fils_trouves < 5; i++) {
				zc_plier(plie, sizeof(plie), msg.fils[i].nom);
				if (strstr(plie, cherche) || strstr(msg.fils[i].adresse, cherche)) fils_trouves[n_fils_trouves++] = i;
			}
		}
	}
	int n = msg_recherche(tape_recherche, n_trouves, TRANCHE_TROUVES, trouve_recu, NULL);
	trouves_fin = n < TRANCHE_TROUVES;
}

/* Un extrait : les mots trouvés (entre \1 et \2) en couleur d'accent. */
static double extrait(cairo_t *cr, const char *s, double x, double y, double largeur) {
	char simple[260];
	size_t o = 0;
	for (const char *c = s; *c && o + 1 < sizeof(simple); c++) {
		if (*c != 1 && *c != 2) simple[o++] = *c;
	}
	simple[o] = 0;
	cairo_set_source_rgb(cr, 0.85, 0.85, 0.85);
	double h = zmc_text_raw(cr, simple, FONT_REGULAR, 14, x, y, largeur);
	/* les mots trouvés, soulignés en couleur d'accent sous la première ligne
	 * où ils tombent : la place se mesure sur le texte qui les précède */
	const char *d = strchr(s, 1);
	if (d && !strchr(simple, '\n')) {
		char avant[260];
		size_t a = 0;
		for (const char *c = s; c < d && a + 1 < sizeof(avant); c++) {
			if (*c != 1 && *c != 2) avant[a++] = *c;
		}
		avant[a] = 0;
		const char *f = strchr(d, 2);
		char mot[120];
		snprintf(mot, sizeof(mot), "%.*s", f ? (int)(f - d - 1) : 0, d + 1);
		double x0 = x + zmc_text_width_raw(avant, FONT_REGULAR, 14);
		double lm = zmc_text_width_raw(mot, FONT_REGULAR, 14);
		if (x0 + lm <= x + largeur) {
			zmc_accent(cr);
			cairo_rectangle(cr, x0, y + 19, lm, 2);
			cairo_fill(cr);
		}
	}
	return h;
}

static double dessiner_recherche(cairo_t *cr) {
	double y = zmc_header(cr, "search");
	y = zmc_textbox(cr, y, "Words to find in messages", tape_recherche, focus == 2, ACT_CASE, 2);
	if (!tape_recherche[0]) return y + 20;
	for (int i = 0; i < n_fils_trouves; i++) {
		const struct msg_fil *f = &msg.fils[fils_trouves[i]];
		y = zmc_entry(cr, y, f->nom, f->adresse, ACT_FIL_TROUVE, i);
	}
	if (n_fils_trouves) y += 6;
	if (!n_trouves) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		return y + zmc_text(cr, "No message holds these words.", FONT_REGULAR, 14, ZMC_MARGIN, y,
			zmc.width - 2 * ZMC_MARGIN) + 20;
	}
	for (int i = 0; i < n_trouves; i++) {
		const struct msg_trouve *r = &trouves[i];
		int rang = msg_fil_rang(r->fil);
		const char *qui = rang >= 0 ? msg.fils[rang].nom : "?";
		char quand[40];
		quand_texte(r->quand, quand, sizeof(quand));
		double lq = zmc_text_width(quand, FONT_REGULAR, 12.5), haut = y;
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_line_raw(cr, qui, FONT_SEMILIGHT, 20, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN - lq - 10);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text(cr, quand, FONT_REGULAR, 12.5, zmc.width - ZMC_MARGIN - lq, y + 6, 0);
		y += 30;
		y += extrait(cr, r->extrait, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 14;
		zmc_add_hit(0, haut - 4, zmc.width, y - haut, ACT_TROUVE, i);
	}
	if (!trouves_fin) {
		cairo_set_source_rgb(cr, 1, 1, 1);
		y = zmc_button(cr, ZMC_MARGIN, y + 4, zmc.width - 2 * ZMC_MARGIN, "more results", ACT_PLUS_RESULTATS, 0);
	}
	return y + 20;
}

/* ---- le pied fixe ------------------------------------------------------------------ */

static double pied_hauteur(int page) {
	if (deux_colonnes() && (page == P_FILS || page == P_FIL)) {
		double l = ZC_RANGEE_H + 8;
		return msg.fil ? fmax(l, case_h + 18 + ZC_RANGEE_H + 4) : l;
	}
	switch (page) {
	case P_FILS: return ZC_RANGEE_H + 8;
	case P_FIL:
	case P_NOUVEAU: return case_h + 18 + ZC_RANGEE_H + 4;
	default: return 0;
	}
}

static void dessiner_case(cairo_t *cr, int page) {
	const double lc = col_l - 2 * ZMC_MARGIN, g = col_g + ZMC_MARGIN;
	bool pointille = zmc.style == ZMC_STYLE_DOTMATRIX;
	cairo_rectangle(cr, g, 8, lc, case_h);
	if (pointille) {
		cairo_set_source_rgb(cr, 1, 1, 1);
		cairo_set_line_width(cr, 1);
		cairo_stroke(cr);
	} else {
		if (focus == 0) cairo_set_source_rgb(cr, 1, 1, 1);
		else cairo_set_source_rgb(cr, 0.82, 0.82, 0.82);
		cairo_fill(cr);
	}
	cairo_new_path(cr);
	bool plein = brouillon[0] || focus == 0;
	if (pointille) cairo_set_source_rgb(cr, plein ? 1 : 0.6, plein ? 1 : 0.6, plein ? 1 : 0.6);
	else if (plein) cairo_set_source_rgb(cr, 0, 0, 0);
	else cairo_set_source_rgb(cr, 0.35, 0.35, 0.35);
	if (plein) {
		const char *t = case_texte();
		double dedans = lc - 20, tout;
		texte_hauteur_mesure(cr, t, FONT_REGULAR, CASE_TAILLE, dedans, &tout);
		cairo_save(cr);
		cairo_rectangle(cr, g, 8, lc, case_h);
		cairo_clip(cr);
		zmc_text_raw(cr, t, FONT_REGULAR, CASE_TAILLE, g + 10, 8 + 11 - fmax(0, tout + 22 - case_h), dedans);
		cairo_restore(cr);
	} else {
		zmc_text_line(cr, "type a text message", FONT_REGULAR, CASE_TAILLE, g + 10, 19, lc - 20);
	}
	zmc_add_hit(g, 8, lc, case_h, ACT_CASE, 0);
	cairo_new_path(cr);
	/* les cercles communs (shell 6), calés à droite : appeler, envoyer, « ... » */
	double rang = case_h + 18;
	struct zc_cercle c[3];
	int n = 0;
	if (page == P_FIL && !msg_lettres_seules(adresse_fil))
		c[n++] = (struct zc_cercle){ .picto = "appeler", .etiquette = "call", .action = ACT_APPELER };
	c[n++] = (struct zc_cercle){ .picto = "envoyer", .etiquette = "send", .action = ACT_ENVOYER, .eteint = !brouillon[0] };
	c[n++] = (struct zc_cercle){ .picto = "plus", .etiquette = "more", .action = ACT_PLUS_OPTIONS, .actif = options };
	zc_cercles(cr, c, n, col_g + col_l - ZMC_MARGIN, rang);
	/* à gauche : la note, sinon le compte des parties */
	double dx = g, dl = col_g + col_l - ZMC_MARGIN - (n * ZC_CERCLE_D + (n - 1) * ZC_CERCLE_ECART) - 12 - dx;
	if (note[0]) {
		zmc_accent(cr);
		zmc_text_raw(cr, note, FONT_REGULAR, 12, dx, rang + 4, dl);
	} else if (brouillon[0]) {
		char compte[40];
		int u, s, p;
		msg_taille_sms(brouillon, &u, &s, &p);
		if (p > 1) snprintf(compte, sizeof(compte), "%d/%d (%d)", u, s, p);
		else snprintf(compte, sizeof(compte), "%d/%d", u, s);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_raw(cr, compte, FONT_REGULAR, 12, dx, rang + 16, 0);
	}
}

static double pied(cairo_t *cr, int page) {
	if (!cr) return pied_hauteur(page);
	mise_en_page();
	bool deux = deux_colonnes() && (page == P_FILS || page == P_FIL);
	if (page == P_FILS || deux) {
		cairo_set_source_rgb(cr, 0.1, 0.1, 0.1);
		cairo_rectangle(cr, 0, 0, liste_l, pied_hauteur(page));
		cairo_fill(cr);
		if (choisir) {
			const struct zc_cercle c[] = {
				{ .picto = "supprimer", .etiquette = "delete", .action = ACT_SUPPRIMER_CHOIX },
				{ .picto = "annuler", .etiquette = "cancel", .action = ACT_CHOISIR },
			};
			zc_cercles(cr, c, 2, liste_l - ZMC_MARGIN, 4);
		} else {
			const struct zc_cercle c[] = {
				{ .picto = "ajouter", .etiquette = "new", .action = ACT_NOUVEAU },
				{ .picto = "chercher", .etiquette = "search", .action = ACT_CHERCHER },
				{ .picto = "selection", .etiquette = "select", .action = ACT_CHOISIR },
			};
			zc_cercles(cr, c, 3, liste_l - ZMC_MARGIN, 4);
		}
		if (deux && msg.fil) dessiner_case(cr, P_FIL);
		return pied_hauteur(page);
	}
	if (page == P_FIL || page == P_NOUVEAU) dessiner_case(cr, page);
	return pied_hauteur(page);
}

/* Le menu « ... » d'une conversation ou d'un nouveau message : le panneau
 * commun (zc_menu), au-dessus du pied, en dernier dans la page. */
static void menu_options(cairo_t *cr, int page) {
	static const char *const fil[] = { "delete conversation" }, *const nouveau[] = { "discard draft" };
	const struct zc_menu m = { .lignes = page == P_FIL ? fil : nouveau, .n_lignes = 1,
		.action_ligne = ACT_OPTION, .action_fermer = ACT_PLUS_OPTIONS };
	zc_menu(cr, &m);
}

static double dessiner(cairo_t *cr, int page) {
	double h = 0;
	mise_en_page();
	if (deux_colonnes() && (page == P_FILS || page == P_FIL)) {
		h = dessiner_deux(cr);
		if (options && msg.fil) menu_options(cr, P_FIL);
		return h;
	}
	switch (page) {
	case P_FILS: return dessiner_fils(cr);
	case P_FIL: h = dessiner_fil(cr); break;
	case P_NOUVEAU: h = dessiner_nouveau(cr); break;
	case P_RECHERCHE: return dessiner_recherche(cr);
	}
	if (options) menu_options(cr, page);
	return h;
}

/* ---- ouvrir, quitter, envoyer -------------------------------------------------------- */

static void garder_brouillon(void) {
	if (rendu || !msg.fil) return;
	char avant[MSG_TEXTE_MAX + 8];
	msg_brouillon_lire(msg.fil, avant, sizeof(avant));
	if (strcmp(avant, brouillon)) msg_brouillon(msg.fil, brouillon);
}

static void ouvrir_fil_sur(int64_t id, int64_t message) {
	options = false;
	note[0] = 0;
	focus = -1;
	brouillon[0] = 0;
	nom_fil[0] = adresse_fil[0] = 0;
	if (!(message ? msg_fil_ouvrir_sur(id, message, !rendu) : msg_fil_ouvrir(id, !rendu))) return;
	struct zct_fil f;
	if (zct_fil_lire(msg.t, id, &f) == ZCT_OK) {
		snprintf(adresse_fil, sizeof(adresse_fil), "%s", f.adresse);
		snprintf(nom_fil, sizeof(nom_fil), "%s", f.contact_id && f.affichage[0] ? f.affichage :
			f.adresse[0] && strcmp(f.adresse, "?") ? f.adresse : ZT_("unknown sender"));
	}
	if (msg_brouillon_lire(id, brouillon, sizeof(brouillon)) && brouillon[0]) {
		snprintf(note, sizeof(note), "%s", ZT_("Draft, not sent yet."));
	}
	case_mesurer();
	/* lu : la liste perd sa marque */
	int r = msg_fil_rang(id);
	if (r >= 0) {
		msg.fils[r].non_lus = 0;
		revision_liste++;
	}
}

static void ouvrir_fil(int64_t id) { ouvrir_fil_sur(id, 0); }

static void recharger(void) {
	zmc_list_lock(true);
	msg_fils_charger();
	revision_liste++;
	if (n_choisis < msg.n_fils) {
		bool *n = realloc(choisis, (size_t)(msg.n_fils + 1) * sizeof(*n));
		if (n) {
			memset(n + n_choisis, 0, (size_t)(msg.n_fils + 1 - n_choisis) * sizeof(*n));
			choisis = n;
			n_choisis = msg.n_fils + 1;
		}
	}
	zmc_list_lock(false);
	if (!rendu) msg_tuile_ecrire();	/* la tuile et le compteur du verrouillage suivent */
}

static void dire_envoi(enum msg_envoi r) {
	const char *n = "";
	switch (r) {
	case MSG_ENVOYE: n = ""; break;
	case MSG_VIDE: n = "Nothing to send yet."; break;
	case MSG_SANS_REPONSE: n = "This sender cannot take replies."; break;
	case MSG_ADRESSE: n = zmc.page == P_NOUVEAU ? "Who to? Type a number, or pick a name." :
		"This sender cannot take replies."; break;
	case MSG_TROP_LONG: n = "This message is too long."; break;
	case MSG_MODEM: n = "Modem unavailable. Your draft is kept."; break;
	case MSG_MODEM_PERDU: n = "Modem unavailable. Draft not saved."; break;
	case MSG_BASE: n = "Messages cannot write to its base."; break;
	}
	snprintf(note, sizeof(note), "%s", n[0] ? ZT_(n) : "");
}

static void armer_attente(void);

static void envoyer(void) {
	const char *adresse = zmc.page == P_NOUVEAU ? destinataire : adresse_fil;
	char numero[48];
	/* un nom tapé en entier vaut son numéro */
	if (zmc.page == P_NOUVEAU && msg_lettres_seules(destinataire) && n_proposes == 1) {
		snprintf(numero, sizeof(numero), "%s", proposes[0].numero);
		adresse = numero;
	}
	int64_t fil = 0;
	enum msg_envoi r = msg_envoyer(adresse, brouillon, &fil);
	dire_envoi(r);
	if (r == MSG_ENVOYE || r == MSG_MODEM) {
		zmc_haptic("click");
		brouillon[0] = 0;
		msg_recherche_suivre();
		recharger();
		if (fil && fil != msg.fil) {
			ouvrir_fil(fil);
			dire_envoi(r);
			if (r == MSG_MODEM) msg_brouillon_lire(fil, brouillon, sizeof(brouillon));
			focus = 0;
			zmc_go_end(page_fil(), 1);
		} else {
			msg_fil_relire();
			if (r == MSG_MODEM) msg_brouillon_lire(msg.fil, brouillon, sizeof(brouillon));
		}
		zmc_scroll_end();
		armer_attente();
	} else if (r == MSG_ADRESSE && zmc.page == P_NOUVEAU) {
		focus = 1;
	}
	case_mesurer();
}

static void quitter_page(void) {
	if (fil_visible()) garder_brouillon();
	if (zmc.page == P_NOUVEAU && brouillon[0] && destinataire[0] && !rendu) {
		/* un message commencé pour quelqu'un : gardé dans son fil */
		char numero[48];
		msg_numero(numero, sizeof(numero), destinataire);
		int64_t fil = numero[0] ? msg_fil_de(numero, true) : 0;
		if (fil) msg_brouillon(fil, brouillon);
	}
	focus = -1;
	options = false;
	note[0] = 0;
	zmc_keyboard(false);
	msg_fil_fermer();
	recharger();
}

/* ---- ce que font les touchers ------------------------------------------------------------ */

static void lancer_appel(void) {
	char numero[48];
	msg_numero(numero, sizeof(numero), adresse_fil);
	if (!numero[0]) return;
	const char *argv[] = { "ztphone", "--call", numero, NULL };
	zc_lancer(argv);
}

static void activer(int action, int arg) {
	switch (action) {
	case ACT_OUVRIR:
		if (arg < 0 || arg >= msg.n_fils) break;
		if (choisir) {
			if (arg < n_choisis) choisis[arg] = !choisis[arg];
			revision_liste++;
			break;
		}
		if (deux_colonnes()) {
			garder_brouillon();
			ouvrir_fil(msg.fils[arg].id);
			zmc_scroll_end();
			break;
		}
		ouvrir_fil(msg.fils[arg].id);
		zmc_go_end(P_FIL, 1);
		zmc_scroll_end();
		break;
	case ACT_NOUVEAU:
		destinataire[0] = brouillon[0] = note[0] = 0;
		n_proposes = 0;
		options = false;
		focus = 1;
		case_mesurer();
		zmc_go(P_NOUVEAU, 1);
		zmc_keyboard(true);
		break;
	case ACT_CHERCHER:
		tape_recherche[0] = 0;
		n_trouves = n_fils_trouves = 0;
		focus = 2;
		msg_recherche_suivre();
		zmc_go(P_RECHERCHE, 1);
		zmc_keyboard(true);
		break;
	case ACT_CHOISIR:
		choisir = !choisir;
		if (choisis) memset(choisis, 0, (size_t)n_choisis * sizeof(*choisis));
		revision_liste++;
		break;
	case ACT_SUPPRIMER_CHOIX: {
		int64_t ids[64];
		int n = 0;
		for (int i = 0; i < msg.n_fils && i < n_choisis; i++) {
			if (!choisis[i]) continue;
			ids[n++] = msg.fils[i].id;
			if (n == 64) {
				for (int k = 0; k < n; k++) msg_supprimer(ids[k]);
				n = 0;
			}
		}
		for (int k = 0; k < n; k++) msg_supprimer(ids[k]);
		choisir = false;
		zmc_haptic("click");
		recharger();
		break;
	}
	case ACT_CASE:
		focus = arg;
		note[0] = 0;
		if (!rendu) zmc_keyboard(true);
		case_mesurer();
		if (fil_visible()) zmc_scroll_end();
		break;
	case ACT_ENVOYER:
		envoyer();
		break;
	case ACT_APPELER:
		lancer_appel();
		break;
	case ACT_PLUS_OPTIONS:
		options = !options;
		if (options) zmc_keyboard(false);
		break;
	case ACT_OPTION:
		options = false;
		if (zmc.page == P_NOUVEAU) {
			brouillon[0] = 0;
			case_mesurer();
			break;
		}
		if (msg.fil) {
			int64_t id = msg.fil;
			brouillon[0] = 0;
			msg_supprimer(id);
			zmc_haptic("click");
			quitter_page();
			zmc_go(P_FILS, -1);
		}
		break;
	case ACT_PROPOSE:
		if (arg >= 0 && arg < n_proposes) {
			snprintf(destinataire, sizeof(destinataire), "%s", proposes[arg].numero);
			n_proposes = 0;
			focus = 0;
			case_mesurer();
		}
		break;
	case ACT_PRECEDENTS:
		msg_fil_plus();
		break;
	case ACT_RENVOYER:
		if (arg >= 0 && arg < msg.n_bulles) {
			enum msg_envoi r = msg_renvoyer(msg.bulles[arg].id);
			dire_envoi(r == MSG_MODEM ? MSG_MODEM_PERDU : r);
			if (r == MSG_MODEM) snprintf(note, sizeof(note), "%s", ZT_("Modem unavailable. Not sent."));
			msg_fil_relire();
			recharger();
			armer_attente();
			zmc_scroll_end();
		}
		break;
	case ACT_MENU:
		if (menu_pour >= 0 && menu_pour < msg.n_fils) {
			msg_supprimer(msg.fils[menu_pour].id);
			zmc_haptic("click");
			recharger();
		}
		menu_pour = -1;
		zmc_list_freeze(false);
		break;
	case ACT_MENU_FERMER:
		menu_pour = -1;
		zmc_list_freeze(false);
		break;
	case ACT_TROUVE:
		if (arg >= 0 && arg < n_trouves) {
			/* le fil s'ouvre en haut, sur le message trouvé (marqué), pas sur sa fin */
			ouvrir_fil_sur(trouves[arg].fil, trouves[arg].message);
			zmc_keyboard(false);
			zmc_go(page_fil(), 1);
		}
		break;
	case ACT_FIL_TROUVE:
		if (arg >= 0 && arg < n_fils_trouves) {
			ouvrir_fil(msg.fils[fils_trouves[arg]].id);
			zmc_keyboard(false);
			zmc_go_end(page_fil(), 1);
			zmc_scroll_end();
		}
		break;
	case ACT_DEPLIER:
		if (arg >= 0 && arg < msg.n_bulles) bulle_depliee = msg.bulles[arg].id;
		break;
	case ACT_PLUS_RESULTATS:
		chercher(true);
		break;
	}
}

static bool tenir(int action, int arg) {
	if (zmc.page == P_FILS && action == ACT_OUVRIR && !choisir && menu_pour < 0) {
		menu_pour = arg;
		zmc_list_freeze(true);
		return true;
	}
	return false;
}

static void taper(const char *t) {
	if (focus < 0 || (zmc.page == P_FILS && !fil_visible())) return;
	char *f = focus == 1 ? destinataire : focus == 2 ? tape_recherche : brouillon;
	size_t l = strlen(f), max = focus == 1 ? sizeof(destinataire) - 1 :
		focus == 2 ? sizeof(tape_recherche) - 1 : MSG_TEXTE_MAX;
	note[0] = 0;
	if (t[0] == '\b') {
		while (l > 0 && ((unsigned char)f[l - 1] & 0xc0) == 0x80) l--;
		f[l > 0 ? l - 1 : 0] = 0;
	} else if (t[0] == '\n') {
		if (focus == 1) focus = 0;
		else if (focus == 0 && l < max) { f[l] = '\n'; f[l + 1] = 0; }
	} else if (l + strlen(t) <= max) {
		strcat(f, t);
	}
	if (focus == 1) proposer();
	if (focus == 2) chercher(false);
	case_mesurer();
	if (fil_visible()) zmc_scroll_end();
}

static bool retour(void) {
	if (options) { options = false; zmc_redraw(); return true; }
	if (menu_pour >= 0) { menu_pour = -1; zmc_list_freeze(false); zmc_redraw(); return true; }
	if (choisir) { choisir = false; revision_liste++; zmc_redraw(); return true; }
	if (zmc.page == P_FILS && deux_colonnes() && msg.fil) {
		/* tablette : le fil ouvert se ferme, la liste reste */
		garder_brouillon();
		focus = -1;
		options = false;
		note[0] = 0;
		zmc_keyboard(false);
		msg_fil_fermer();
		recharger();
		zmc_redraw();
		return true;
	}
	if (zmc.page != P_FILS) {
		quitter_page();
		zmc_go(P_FILS, -1);
		return true;
	}
	return false;
}

static void retaille(void) {
	mise_en_page();
	case_mesurer();
	revision_liste++;
}

const struct zmc_app messages_appli = {
	.app_id = "ztmessages", .title = "Messages", .caps = "MESSAGING", .safe_area = true,
	.render = dessiner, .activate = activer, .back = retour, .text = taper, .hold = tenir,
	.footer = pied, .resized = retaille,
};

/* ---- rien ne tourne au repos -------------------------------------------------------------- */

static bool en_attente;

static bool cherche_attente(const struct msg_fil *f) { return !strcmp(f->etat, "attente"); }

static void attente_tic(void) {
	bool change = msg_perimer();
	en_attente = false;
	for (int i = 0; i < msg.n_fils; i++) en_attente = en_attente || cherche_attente(&msg.fils[i]);
	if (change) {
		recharger();
		if (msg.fil) msg_fil_relire();
		zmc_redraw();
	}
	if (!en_attente && !change) zmc_every(0, NULL);
}

/* Une minuterie seulement tant qu'un envoi attend son verdict (900 s au plus). */
static void armer_attente(void) {
	if (rendu) return;
	zmc_every(30000, attente_tic);
}

static void evenement(int fd, void *data) {
	(void)fd;
	(void)data;
	if (!msg_evenements()) return;
	msg_recherche_suivre();
	recharger();
	if (msg.fil) {
		msg_fil_relire();
		if (fil_visible() && zmc.active && !msg.lecture_seule) {
			zct_fil_marquer_lu(msg.t, msg.fil);
			int r = msg_fil_rang(msg.fil);
			if (r >= 0) msg.fils[r].non_lus = 0;
		}
		if (fil_visible()) zmc_scroll_end();
	}
	if (zmc.page == P_RECHERCHE && tape_recherche[0]) chercher(false);
	zmc_redraw();
}

void messages_surveiller(void) {
	if (!msg.t) return;
	int fd = zct_fd(msg.t);
	if (fd >= 0) zmc_watch_fd(fd, evenement, NULL);
	for (int i = 0; i < msg.n_fils; i++) {
		if (cherche_attente(&msg.fils[i])) { armer_attente(); break; }
	}
}

/* ---- démarrage ------------------------------------------------------------------------------ */

bool messages_init(const struct zct_options *o, const char *index) {
	zc_init("messages");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
	bool ok = msg_ouvrir(o);
	if (ok) {
		msg_recherche_ouvrir(index);
		msg_perimer();
		msg_recherche_suivre();
	}
	recharger();
	return ok;
}

int messages_adresse(const char *adresse) {
	char numero[48];
	msg_numero(numero, sizeof(numero), adresse);
	if (!numero[0]) return P_FILS;
	int64_t fil = msg_fil_de(numero, false);
	if (fil) {
		ouvrir_fil(fil);
		focus = 0;
		return P_FIL;
	}
	/* personne encore : la page « nouveau », le destinataire rempli */
	snprintf(destinataire, sizeof(destinataire), "%s", numero);
	focus = 0;
	case_mesurer();
	return P_NOUVEAU;
}

void messages_rendu_texte(int page, const char *texte, bool f) {
	rendu = true;
	if (page == P_RECHERCHE) {
		snprintf(tape_recherche, sizeof(tape_recherche), "%s", texte ? texte : "");
		focus = f ? 2 : -1;
		chercher(false);
	} else if (page == P_NOUVEAU) {
		snprintf(destinataire, sizeof(destinataire), "%s", texte ? texte : "");
		focus = f ? 1 : -1;
		proposer();
	} else if (page == P_FIL) {
		if (texte) snprintf(brouillon, sizeof(brouillon), "%s", texte);
		focus = f ? 0 : -1;
		case_mesurer();
	} else if (page == P_FILS) {
		if (texte && !strcmp(texte, "choisir")) choisir = true;
	}
}

void messages_ouvrir_pour_rendu(int64_t id) {
	rendu = true;
	ouvrir_fil(id);
}

void messages_ouvrir_sur_pour_rendu(int64_t id, int64_t message) {
	rendu = true;
	ouvrir_fil_sur(id, message);
}

/* Pour les rendus : le premier résultat de la dernière recherche. */
bool messages_premier_trouve(struct msg_trouve *t) {
	if (!n_trouves) return false;
	*t = trouves[0];
	return true;
}

/* Pour les tests : la page montre-t-elle deux colonnes ? */
bool messages_deux_colonnes(void) { mise_en_page(); return deux_colonnes(); }

/* Pour les tests : déplier une bulle par l'identifiant de son message. */
void messages_deplier(int64_t message) { bulle_depliee = message; }
