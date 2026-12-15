// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/telephone : Téléphone (ztphone) hors de l'appel lui-même :
 * trois onglets en pivot (journal, appel rapide, clavier), la fiche d'un
 * numéro, les urgences côté interface. Sur la base de téléphonie (zct).
 *   journal	lu par tranches dans la base, joint aux fiches par la clé du
 *		numéro (06… et +33… sont une seule personne) ; appels masqués et
 *		manqués non vus marqués ; plus de relecture du fichier à chaque dessin.
 *   rapide	les tuiles d'appel rapide, reliées aux fiches : renommer la
 *		personne change la tuile ; rangs 2 à 9 = appui long sur la touche du
 *		clavier (question 5 de l'étude, réponse c).
 *   clavier	suggestions par la base (chiffres du numéro, lettres des touches) ;
 *		codes de service jamais envoyés en appel, *#06# demande l'IMEI ;
 *		un numéro d'urgence part dans tous les états de la carte.
 * Modèle lu en entier : phone/ztphone.c de ztMETRO 0.5.3.3. Code à nous.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <ctype.h>
#include <math.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include "telephone.h"

#define MARGE ZMC_MARGIN
#define JOURNAL_MAX 300		/* une tranche ; le reste de la base reste où il est */
#define IMEI_ATTENTE_MS 15000

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

struct telephone tel = { .menu_pour = -1, .menu_rapide = -1 };
static uint32_t imei_demande;

/* ---- données ------------------------------------------------------------------ */

static bool garder_appel(const struct zct_appel *a, void *arg)
{
	(void)arg;
	tel.journal[tel.n_journal++] = *a;
	return tel.n_journal < JOURNAL_MAX;
}

static bool garder_rapide(const struct zct_rapide *r, void *arg)
{
	(void)arg;
	struct zct_rapide *p = realloc(tel.rapides, (size_t)(tel.n_rapides + 1) * sizeof(*p));
	if (!p)
		return false;
	tel.rapides = p;
	tel.rapides[tel.n_rapides++] = *r;
	return true;
}

void telephone_recharger(void)
{
	if (!tel.journal)
		tel.journal = calloc(JOURNAL_MAX, sizeof(*tel.journal));
	tel.n_journal = 0;
	if (tel.journal)
		zct_appel_lister(tel.t, 0, JOURNAL_MAX, garder_appel, NULL);
	tel.n_rapides = 0;
	zct_rapide_lister(tel.t, garder_rapide, NULL);
}

static bool garder_suggestion(const struct zct_ligne *l, void *arg)
{
	(void)arg;
	tel.suggestions[tel.n_suggestions++] = *l;
	return tel.n_suggestions < 8;
}

static void suggerer(void)
{
	tel.n_suggestions = 0;
	if (strlen(tel.chiffres) >= 2 && strspn(tel.chiffres, "0123456789") == strlen(tel.chiffres))
		zct_contact_suggerer(tel.t, tel.chiffres, 8, garder_suggestion, NULL);
}

/* Le nom d'un numéro, ou NULL. */
static const char *nom_de(const char *numero, struct zct_ligne *l)
{
	return numero[0] && zct_contact_du_numero(tel.t, numero, l) == ZCT_OK ? l->affichage : NULL;
}

/* ---- composer ----------------------------------------------------------------- */

static void lancer(const char *a, const char *b, const char *c)
{
	const char *argv[] = { a, b, c, NULL };
	if (!tel.rendu)
		zc_lancer(argv);
}

static bool code_de_service(const char *s)
{
	return strpbrk(s, "*#") != NULL;
}

static void sur_le_clavier(const char *numero, const char *note)
{
	snprintf(tel.chiffres, sizeof(tel.chiffres), "%.38s", numero);
	tel.note = note;
	tel.note_brute[0] = 0;
	suggerer();
	if (zmc.page != P_CLAVIER && !tel.rendu)
		zmc_go(P_CLAVIER, 1);
}

/* Compose ; ce qui ne peut pas partir reste sur le clavier, avec pourquoi. */
bool telephone_composer(const char *numero)
{
	char net[48];
	size_t o = 0;
	if (!numero || !numero[0])
		return false;
	for (const char *p = numero; *p && o + 1 < sizeof(net); p++)
		if (isdigit((unsigned char)*p) || *p == '+' || *p == '*' || *p == '#')
			net[o++] = *p;
	net[o] = 0;
	if (!net[0])
		return false;
	zct_modem_lire(&tel.m, NULL);
	bool urgence = zct_urgence_carte(net, &tel.m);
	/* un appel en cours (ou qui finit) n'arrête jamais une urgence : zmodemd
	 * lâche l'appel en cours et fait partir l'urgence (son R7) ; revue de
	 * l'appel d'urgence, suite 3 du shell 21 */
	if ((appel_en_cours() || tel.a.fini) && !urgence)
		return false;
	if (code_de_service(net)) {
		sur_le_clavier(net, "Service codes are not sent as calls");
		return false;
	}
	if (tel.urgence_seule && !urgence) {
		sur_le_clavier(net, "Only emergency numbers can be called from here");
		return false;
	}
	/* un numéro d'urgence part dans tous les états de la carte (zmodemd, lot 5 du shell 15) */
	if (!tel.m.present || (strcmp(tel.m.modem, "en ligne") && !urgence)) {
		bool demarre = !strcmp(tel.m.modem, "demarrage") || !strcmp(tel.m.modem, "redemarrage");
		sur_le_clavier(net, demarre ? "Modem starting: no calls yet" : "Modem off: no calls");
		return false;
	}
	if (!zct_modem_appeler(NULL, net)) {
		sur_le_clavier(net, "Modem off: no calls");
		return false;
	}
	appel_compose(net);
	return true;
}

/* ---- *#06# : l'IMEI, lu dans l'état sans stdio, effacé dès qu'il ne sert plus ---- */

static void imei_oublier(void)
{
	explicit_bzero(tel.note_brute, sizeof(tel.note_brute));
	imei_demande = 0;
}

static bool chiffres_exacts(const char *s, size_t n)
{
	return strlen(s) == n && strspn(s, "0123456789") == n;
}

static void imei_lire(void)
{
	char tampon[2048], imei[20] = "", sv[4] = "";
	const char *env = getenv("ZT_CELL_STATUS");
	int fd = open(env && env[0] ? env : ZCT_MODEM_ETAT, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
	ssize_t n = fd >= 0 ? read(fd, tampon, sizeof(tampon) - 1) : -1;
	if (fd >= 0)
		close(fd);
	if (n > 0) {
		tampon[n] = 0;
		char *garde = NULL;
		for (char *l = strtok_r(tampon, "\n", &garde); l; l = strtok_r(NULL, "\n", &garde)) {
			if (!strncmp(l, "imei=", 5) && chiffres_exacts(l + 5, 15))
				snprintf(imei, sizeof(imei), "%s", l + 5);
			else if (!strncmp(l, "imei_sv=", 8) && chiffres_exacts(l + 8, 2))
				snprintf(sv, sizeof(sv), "%s", l + 8);
		}
	}
	explicit_bzero(tampon, sizeof(tampon));
	if (imei[0]) {
		snprintf(tel.note_brute, sizeof(tel.note_brute), "%s%s%s", imei, sv[0] ? " · SV " : "", sv);
		tel.note = "IMEI, from the modem";
		imei_demande = 0;
	} else if (imei_demande && zmc_now_ms() - imei_demande > IMEI_ATTENTE_MS) {
		tel.note = "The modem gave no IMEI";
		imei_demande = 0;
	}
	explicit_bzero(imei, sizeof(imei));
}

static void imei_code(void)
{
	tel.chiffres[0] = 0;
	imei_oublier();
	zct_modem_lire(&tel.m, NULL);
	if (strcmp(tel.m.modem, "en ligne")) {
		tel.note = "Modem off: IMEI unavailable";
		return;
	}
	zct_modem_dire(NULL, "imei");
	tel.note = "IMEI asked of the modem";
	imei_demande = zmc_now_ms() | 1;
	imei_lire();	/* ce que l'état a déjà ; la réponse arrive par inotify */
}

/* ---- tonalité des touches : par ztos-sounds, comme le modèle ---------------------- */

static void tonalite(int touche)
{
	static int fd = -1;
	if (tel.rendu)
		return;
	int index = 10 + (touche == '*' ? 10 : touche == '#' ? 11 : touche - '0');
	if (fd < 0)
		fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	struct sockaddr_un vers = { .sun_family = AF_UNIX };
	snprintf(vers.sun_path, sizeof(vers.sun_path), "%s/ztos-sounds.sock",
		getenv("XDG_RUNTIME_DIR") ? getenv("XDG_RUNTIME_DIR") : "/run/user/1000");
	unsigned char paquet[2] = { (unsigned char)index, 42 };
	if (fd >= 0)
		sendto(fd, paquet, sizeof(paquet), MSG_DONTWAIT, (struct sockaddr *)&vers, sizeof(vers));
}

/* ---- dessin --------------------------------------------------------------------- */

static void vignette(cairo_t *cr, double x, double y, double cote, int64_t id, const char *photo,
		const char *prenom, const char *nom, const char *affichage)
{
	cairo_surface_t *s = photo && photo[0] ? photo_contact(tel.t, photo, (int)(cote * (zmc.scale > 0 ? zmc.scale : 1))) : NULL;
	if (s) {
		zmc_picture(cr, s, x, y, cote);
		return;
	}
	char lettres[16], graine[24];
	struct zc_couleur c;
	if (!zc_initiales(lettres, sizeof(lettres), prenom, nom))
		zc_initiales(lettres, sizeof(lettres), affichage, "");
	snprintf(graine, sizeof(graine), "id:%lld", (long long)id);
	zc_couleur_tirer(&c, zc_graine_texte(graine));
	zc_pastille(cr, lettres, &c, x, y, cote);
}

static void decrire(const struct zct_appel *a, char *out, size_t n)
{
	const char *sens = !strcmp(a->sens, "entrant") ? "Incoming" : "Outgoing";
	if (!strcmp(a->sens, "manque"))
		snprintf(out, n, "%s", ZT_("Missed call"));
	else if (!strcmp(a->fin, "busy"))
		snprintf(out, n, "%s, %s", ZT_(sens), ZT_("busy"));
	else if (!strcmp(a->fin, "noanswer"))
		snprintf(out, n, "%s, %s", ZT_(sens), ZT_("no answer"));
	else if (!strcmp(a->fin, "rejected"))
		snprintf(out, n, "%s, %s", ZT_(sens), ZT_("declined"));
	else if (!strcmp(a->fin, "unassigned"))
		snprintf(out, n, "%s, %s", ZT_(sens), ZT_("number not in service"));
	else if (a->duree > 0)
		snprintf(out, n, ZT_("%s, Duration: %ld:%02ld"), ZT_(sens), a->duree / 60, a->duree % 60);
	else
		snprintf(out, n, "%s", ZT_(sens));
}

static void quand(long t, char *out, size_t n)
{
	struct tm a, m;
	time_t at = t, maintenant = time(NULL);
	localtime_r(&at, &a);
	localtime_r(&maintenant, &m);
	if (a.tm_year == m.tm_year && a.tm_yday == m.tm_yday)
		zt_time(out, n, &a, 1);
	else if (maintenant - at < 6 * 86400) {
		size_t j = zt_strftime(out, n, "%a ", &a);
		if (j < n)
			zt_time(out + j, n - j, &a, 1);
	} else
		zt_date(out, n, &a, 1);
}

/* ---- tablette : deux volets (zc_colonnes, dès 600 points) ------------------------- */

static bool large(struct zc_colonnes *k)
{
	zc_colonnes(k);
	return k->deux;
}

/* Une ligne d'action dans une colonne (celles du cœur prennent toute la largeur). */
static double ligne_action(cairo_t *cr, double x, double l, double y, const char *titre, const char *detail,
		int action, int arg)
{
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line(cr, titre, FONT_SEMILIGHT, 24, x, y + 6, l);
	if (detail && detail[0]) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_line_raw(cr, detail, FONT_REGULAR, 13.5, x, y + 40, l);
	}
	zmc_add_hit(x, y, l, 64, action, arg);
	return y + 70;
}

static void trait_entre(cairo_t *cr, const struct zc_colonnes *k, double y0)
{
	cairo_set_source_rgb(cr, 0.18, 0.18, 0.18);
	cairo_rectangle(cr, k->x2 - 9, y0, 1, zmc.height - y0 - zmc.safe_bottom);
	cairo_fill(cr);
}

static double numero_dans(cairo_t *cr, double X, double L, double y);

static double dessiner_journal(cairo_t *cr)
{
	zmc.pivot_after = "keypad";
	double y = zmc_pivot_next(cr, "history", "speed dial", ZMC_ACT_PIVOT, P_RAPIDE);
	struct zc_colonnes k;
	bool deux = large(&k);
	/* en deux volets, le journal dans la colonne de gauche : MARGE et l y sont relatifs */
	double X = deux ? k.x1 : 0, l = deux ? k.l1 : zmc.width;
	double y0 = y;
	if (!tel.n_journal) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		return y + zmc_text(cr, "Calls you make or receive will appear here. Tap the keypad icon to call someone.",
			FONT_REGULAR, 14, X + MARGE, y, l - 2 * MARGE) + 20;
	}
	double fin = 0;
	double menu_y = -1;
	for (int i = 0; i < tel.n_journal; i++) {
		const struct zct_appel *a = &tel.journal[i];
		char detail[96], heure[32];
		bool manque = !strcmp(a->sens, "manque");
		decrire(a, detail, sizeof(detail));
		quand(a->debut, heure, sizeof(heure));
		if (a->numero[0]) {
			struct zc_cercle rappel = { .picto = "appeler", .action = ACT_RAPPELER, .arg = i };
			zc_cercle(cr, &rappel, X + MARGE + 22, y + 24, ZC_CERCLE_D);
		}
		double hw = zmc_text_width_raw(heure, FONT_REGULAR, 13);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_raw(cr, heure, FONT_REGULAR, 13, X + l - MARGE - hw, y + 6, 0);
		cairo_set_source_rgb(cr, 1, 1, 1);
		const char *nom = a->contact_id ? a->affichage : a->numero[0] ? a->numero : ZT_("hidden number");
		zmc_text_line_raw(cr, nom, FONT_SEMILIGHT, 24, X + MARGE + 58, y, l - MARGE - 58 - hw - 14);
		if (manque)
			zmc_accent(cr);
		else
			cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_line_raw(cr, detail, FONT_REGULAR, 12.5, X + MARGE + 58, y + 31, l - MARGE - 68);
		if (manque && !a->vu) {	/* un manqué pas encore regardé : un point */
			zmc_accent(cr);
			cairo_arc(cr, X + MARGE + 50, y + 10, 4, 0, 2 * M_PI);
			cairo_fill(cr);
		}
		if (a->numero[0])
			zmc_add_hit(X + MARGE + 52, y - 2, l - MARGE - 52, 54, ACT_OUVRIR, i);
		if (i == tel.menu_pour)
			menu_y = y + 52;
		y += 62;
	}
	fin = y + 20;
	if (deux) {
		/* à droite : le numéro touché, sinon le plus récent qui en a un */
		if (!tel.numero[0])
			for (int i = 0; i < tel.n_journal && !tel.numero[0]; i++)
				snprintf(tel.numero, sizeof(tel.numero), "%s", tel.journal[i].numero);
		trait_entre(cr, &k, y0);
		if (tel.numero[0]) {
			double yd = numero_dans(cr, k.x2, k.l2 - MARGE, y0);
			if (yd > fin)
				fin = yd;
		}
	}
	if (tel.menu_pour >= 0 && menu_y >= 0) {
		static const char *const items[] = { "call", "text", "add to speed dial", "add to people" };
		bool connu = tel.journal[tel.menu_pour].contact_id != 0;
		zmc_menu(cr, menu_y, items, connu ? 3 : 4, ACT_MENU, ACT_MENU_FERMER);
	}
	return fin;
}

static double dessiner_rapide(cairo_t *cr)
{
	zmc.pivot_after = "history";
	double y = zmc_pivot_next(cr, "speed dial", "keypad", ZMC_ACT_PIVOT, P_CLAVIER);
	if (!tel.n_rapides) {
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		y += zmc_text(cr, "Looking for quicker calling? Tap the plus sign to add someone to speed dial.",
			FONT_REGULAR, 14, MARGE, y + 8, zmc.width - 2 * MARGE) + 12;
	}
	/* deux tuiles par rangée au téléphone ; autant qu'il en tient sur une tablette */
	const double ecart = 8, h = 112;
	int nc = zc_colonnes_de(zmc.width - 2 * MARGE + ecart, 170 + ecart);
	if (nc < 2)
		nc = 2;
	const double cote = (zmc.width - 2 * MARGE - (nc - 1) * ecart) / nc;
	double menu_y = -1;
	int n = tel.n_rapides + 1;
	for (int i = 0; i < n; i++) {
		double x = MARGE + (i % nc) * (cote + ecart), ty = y + (i / nc) * (h + ecart);
		if (i == tel.n_rapides) {
			cairo_set_source_rgb(cr, 0.13, 0.13, 0.13);
			cairo_rectangle(cr, x, ty, cote, h);
			cairo_fill(cr);
			cairo_set_source_rgb(cr, 1, 1, 1);
			cairo_set_line_width(cr, 2);
			cairo_move_to(cr, x + cote / 2 - 16, ty + h / 2);
			cairo_line_to(cr, x + cote / 2 + 16, ty + h / 2);
			cairo_move_to(cr, x + cote / 2, ty + h / 2 - 16);
			cairo_line_to(cr, x + cote / 2, ty + h / 2 + 16);
			cairo_stroke(cr);
			zmc_add_hit(x, ty, cote, h, ACT_TUILE_PLUS, 0);
			continue;
		}
		const struct zct_rapide *r = &tel.rapides[i];
		zmc_accent(cr);
		cairo_rectangle(cr, x, ty, cote, h);
		cairo_fill(cr);
		if (r->contact_id)
			vignette(cr, x + 10, ty + 10, 40, r->contact_id, r->photo, r->prenom, r->nom, r->affichage);
		char rang[8];
		snprintf(rang, sizeof(rang), "%d", r->rang);
		cairo_set_source_rgb(cr, 1, 1, 1);
		if (r->rang >= 2 && r->rang <= 9)
			zmc_text_raw(cr, rang, FONT_SEMILIGHT, 20, x + cote - 24, ty + 8, 0);
		zmc_text_line_raw(cr, r->contact_id ? r->affichage : r->numero, FONT_SEMILIGHT, 20, x + 12, ty + h - 50, cote - 24);
		cairo_set_source_rgb(cr, 0.88, 0.88, 0.88);
		zmc_text_line(cr, r->contact_id && r->type[0] ? (!strcmp(r->type, "domicile") ? "home" :
			!strcmp(r->type, "travail") ? "work" : !strcmp(r->type, "autre") ? "other" : "mobile") : "number",
			FONT_REGULAR, 12.5, x + 12, ty + h - 26, cote - 24);
		zmc_add_hit(x, ty, cote, h, ACT_TUILE, i);
		if (i == tel.menu_rapide)
			menu_y = ty + h;
	}
	y += ((n + nc - 1) / nc) * (h + ecart) + 16;
	if (tel.menu_rapide >= 0 && menu_y >= 0) {
		static const char *const items[] = { "remove" };
		zmc_menu(cr, menu_y, items, 1, ACT_MENU, ACT_MENU_FERMER);
	}
	return y;
}

static double dessiner_clavier(cairo_t *cr)
{
	static const struct { char t; const char *l; } T[12] = {
		{ '1', "" }, { '2', "ABC" }, { '3', "DEF" }, { '4', "GHI" }, { '5', "JKL" }, { '6', "MNO" },
		{ '7', "PQRS" }, { '8', "TUV" }, { '9', "WXYZ" }, { '*', "" }, { '0', "+" }, { '#', "" },
	};
	zmc.pivot_after = "speed dial";
	double y = tel.urgence_seule ? zmc_header(cr, "emergency call") - 14 :
		zmc_pivot_next(cr, "keypad", "history", ZMC_ACT_PIVOT, P_JOURNAL) - 14;
	/* K0, KW : la colonne du clavier (toute la largeur au téléphone ; à droite en
	 * deux volets, les suggestions à gauche) ; M : sa marge gauche */
	struct zc_colonnes k;
	bool deux = large(&k);
	const double K0 = deux ? k.x2 : 0, KW = deux ? k.l2 - MARGE : zmc.width, M = K0 + MARGE;
	const double y0 = y;
	double l = KW - 2 * MARGE;
	const char *montre = tel.chiffres[0] ? tel.chiffres : tel.note_brute;
	double corps = strlen(montre) > 13 ? 26 : 34;
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_raw(cr, montre, FONT_LIGHT, corps, M, y + (34 - corps) / 2, l - 50);
	bool urgence = zct_urgence_carte(tel.chiffres, &tel.m);
	if (tel.chiffres[0]) {
		double bx = K0 + KW - MARGE - 40, by = y + 8;
		cairo_set_line_width(cr, 2);
		cairo_move_to(cr, bx, by + 12);
		cairo_line_to(cr, bx + 12, by);
		cairo_line_to(cr, bx + 38, by);
		cairo_line_to(cr, bx + 38, by + 24);
		cairo_line_to(cr, bx + 12, by + 24);
		cairo_close_path(cr);
		cairo_move_to(cr, bx + 18, by + 7);
		cairo_line_to(cr, bx + 28, by + 17);
		cairo_move_to(cr, bx + 28, by + 7);
		cairo_line_to(cr, bx + 18, by + 17);
		cairo_stroke(cr);
		zmc_add_hit(bx - 14, y - 4, 68, 52, ACT_EFFACER, 0);
		struct zct_ligne f;
		const char *nom = tel.urgence_seule ? NULL : nom_de(tel.chiffres, &f);
		if (urgence) {
			cairo_set_source_rgb(cr, 0.9, 0.08, 0);
			zmc_text(cr, "emergency number", FONT_REGULAR, 13.5, M, y + 42, l);
		} else if (nom && !tel.note) {
			zmc_accent(cr);
			zmc_text_raw(cr, nom, FONT_REGULAR, 13.5, M, y + 42, l);
		}
	}
	if (tel.note && !urgence) {
		zmc_accent(cr);
		zmc_text(cr, tel.note, FONT_REGULAR, 13.5, M, y + 42, l);
	}
	y += 64;
	const double ecart = 2, kw = (KW - 2 * ecart) / 3, kh = 84;
	const double bh = 46, by = zmc.height - zmc.safe_bottom - bh - 14;
	double haut = by - 12 - 4 * kh - 3 * ecart;
	if (haut < y)
		haut = y;
	/* les suggestions : au-dessus des touches, autant qu'il en tient ; en deux
	 * volets, toute la colonne de gauche */
	double sx = deux ? k.x1 + MARGE : MARGE, sl = deux ? k.l1 - 2 * MARGE : l;
	double sy = deux ? y0 + 6 : y, sbas = deux ? by + bh : haut;
	for (int i = 0; !tel.urgence_seule && i < tel.n_suggestions && sy + 40 <= sbas; i++) {
		const struct zct_ligne *s = &tel.suggestions[i];
		if (!strcmp(s->numero, tel.chiffres))
			continue;
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_line_raw(cr, s->affichage, FONT_REGULAR, 16, sx, sy + 1, sl * 0.62);
		zmc_accent(cr);
		zmc_text_line_raw(cr, s->numero, FONT_REGULAR, 13.5, sx, sy + 21, sl);
		zmc_add_hit(sx - MARGE, sy, sl + 2 * MARGE, 40, ACT_SUGGESTION, i);
		sy += 40;
	}
	if (deux)
		trait_entre(cr, &k, y0);
	for (int i = 0; i < 12; i++) {
		double x = K0 + (i % 3) * (kw + ecart), ky = haut + (i / 3) * (kh + ecart);
		char c[2] = { T[i].t, 0 };
		bool lettres = T[i].l[0] != 0;
		cairo_set_source_rgb(cr, 0.2, 0.2, 0.2);
		cairo_rectangle(cr, x, ky, kw, kh);
		cairo_fill(cr);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_centred(cr, c, FONT_LIGHT, 40, lettres ? x + kw * 0.34 : x + kw / 2, ky + kh / 2 - 26);
		if (lettres) {
			cairo_set_source_rgb(cr, 0.85, 0.85, 0.85);
			zmc_text_raw(cr, T[i].l, FONT_SEMIBOLD, 12, x + kw * 0.56, ky + kh / 2 - 8, 0);
		}
		zmc_add_hit(x, ky, kw, kh, ACT_TOUCHE, T[i].t);
	}
	double bw = tel.urgence_seule ? l : (l - 10) / 2;	/* en urgence : le seul bouton, « appeler » */
	for (int i = 0; i < (tel.urgence_seule ? 1 : 2); i++) {
		double x = M + i * (bw + 10);
		bool appel = i == 0;
		if (appel && urgence) {
			cairo_set_source_rgb(cr, 0.9, 0.08, 0);
			cairo_rectangle(cr, x, by, bw, bh);
			cairo_fill(cr);
		} else {
			cairo_set_source_rgb(cr, 0.4, 0.4, 0.4);
			cairo_set_line_width(cr, 1.5);
			cairo_rectangle(cr, x + 0.75, by + 0.75, bw - 1.5, bh - 1.5);
			cairo_stroke(cr);
		}
		if (!appel && tel.urgence_seule)
			continue;
		cairo_set_source_rgb(cr, 0.92, 0.92, 0.92);
		zmc_text_centred(cr, appel ? (urgence ? "emergency call" : "call") : "save", FONT_REGULAR, 16, x + bw / 2, by + 12);
		zmc_add_hit(x, by, bw, bh, appel ? ACT_COMPOSER : ACT_ENREGISTRER, 0);
	}
	return by + bh + 60;
}

static double *y_numero;	/* où va la ligne suivante de la fiche d'un numéro */
static double x_numero = MARGE, l_numero = 328;	/* sa colonne */

static bool garder_du_numero(const struct zct_appel *a, void *arg)
{
	cairo_t *cr = arg;
	char d[96], h[32], t[140];
	decrire(a, d, sizeof(d));
	quand(a->debut, h, sizeof(h));
	snprintf(t, sizeof(t), "%s · %s", h, d);
	if (!strcmp(a->sens, "manque"))
		zmc_accent(cr);
	else
		cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_raw(cr, t, FONT_REGULAR, 15, x_numero, *y_numero, l_numero);
	*y_numero += 26;
	return true;
}

/* La fiche d'un numéro dans la colonne X, L : au téléphone, toute la page ;
 * en deux volets, à droite du journal (lignes à nous : celles du cœur prennent
 * toute la largeur). */
static double numero_dans(cairo_t *cr, double X, double L, double y)
{
	bool colonne = X > MARGE;
	struct zct_ligne f;
	const char *nom = nom_de(tel.numero, &f);
	x_numero = X;
	l_numero = L;
	cairo_set_source_rgb(cr, 1, 1, 1);
	y += zmc_text_raw(cr, nom ? nom : tel.numero, FONT_LIGHT, 32, X, y - 8, L) + 8;
	y = colonne ? ligne_action(cr, X, L, y, "call", tel.numero, ACT_NUM_APPELER, 0) :
		zmc_entry(cr, y, "call", tel.numero, ACT_NUM_APPELER, 0);
	y = colonne ? ligne_action(cr, X, L, y, "text", tel.numero, ACT_NUM_SMS, 0) :
		zmc_entry(cr, y, "text", tel.numero, ACT_NUM_SMS, 0);
	if (!nom)
		y = colonne ? ligne_action(cr, X, L, y, "add to people", "", ACT_NUM_AJOUTER, 0) :
			zmc_entry(cr, y, "add to people", "", ACT_NUM_AJOUTER, 0);
	int rang = 0;
	for (int i = 0; i < tel.n_rapides; i++) {
		char a[ZCT_CLE], b[ZCT_CLE];
		zct_cle(a, tel.rapides[i].numero, zct_indicatif(tel.t));
		zct_cle(b, tel.numero, zct_indicatif(tel.t));
		if (!strcmp(a, b))
			rang = tel.rapides[i].rang;
	}
	const char *rapide = rang ? "remove from speed dial" : "add to speed dial";
	y = colonne ? ligne_action(cr, X, L, y, rapide, "", ACT_NUM_RAPIDE, rang) :
		zmc_entry(cr, y, rapide, "", ACT_NUM_RAPIDE, rang);
	cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	zmc_text(cr, "Calls", FONT_REGULAR, 13, X, y + 6, 0);
	y += 30;
	y_numero = &y;
	zct_appel_du_numero(tel.t, tel.numero, 50, garder_du_numero, cr);
	y_numero = NULL;
	return y + 20;
}

static double dessiner_numero(cairo_t *cr)
{
	double y = zmc_header(cr, "call");
	return numero_dans(cr, MARGE, zmc.width - 2 * MARGE, y);
}

static double rendre(cairo_t *cr, int page)
{
	switch (page) {
	case P_JOURNAL: return tel.urgence_seule ? dessiner_clavier(cr) : dessiner_journal(cr);
	case P_RAPIDE: return tel.urgence_seule ? dessiner_clavier(cr) : dessiner_rapide(cr);
	case P_CLAVIER: return dessiner_clavier(cr);
	case P_APPEL: return appel_dessiner(cr);
	case P_NUMERO: return tel.urgence_seule ? dessiner_clavier(cr) : dessiner_numero(cr);
	case P_REPONSES: return reponses_dessiner(cr);
	}
	return 0;
}

/* ---- actions --------------------------------------------------------------------- */

static void ajouter_chiffre(char c)
{
	size_t n = strlen(tel.chiffres);
	if (n + 1 < sizeof(tel.chiffres) - 1) {
		tel.chiffres[n] = c;
		tel.chiffres[n + 1] = 0;
	}
	if (tel.note_brute[0] || imei_demande)
		imei_oublier();
	tel.note = NULL;
	if (!strcmp(tel.chiffres, "*#06#"))
		imei_code();
	suggerer();
}

void telephone_activer(int action, int arg)
{
	if (action >= ACT_REPONDRE && action <= ACT_PAVE_APPEL) {
		appel_activer(action, arg);
		if (!tel.rendu)
			zmc_redraw();
		return;
	}
	if (tel.a.fini)
		return;
	switch (action) {
	case ACT_TOUCHE:
		tonalite(arg);
		if (appel_en_cours()) {
			zct_modem_dire(NULL, "dtmf %c", arg);
			break;
		}
		ajouter_chiffre((char)arg);
		break;
	case ACT_EFFACER: {
		size_t n = strlen(tel.chiffres);
		imei_oublier();
		tel.note = NULL;
		if (n)
			tel.chiffres[n - 1] = 0;
		suggerer();
		break;
	}
	case ACT_COMPOSER:
		telephone_composer(tel.chiffres);
		break;
	case ACT_SMS_CLAVIER:
		if (zct_composable(tel.chiffres))
			lancer("ztmessages", tel.chiffres, NULL);
		break;
	case ACT_ENREGISTRER:
		if (zct_composable(tel.chiffres))
			lancer("ztcontacts", "--add", tel.chiffres);
		break;
	case ACT_SUGGESTION:
		if (arg >= 0 && arg < tel.n_suggestions) {
			snprintf(tel.chiffres, sizeof(tel.chiffres), "%s", tel.suggestions[arg].numero);
			suggerer();
		}
		break;
	case ACT_RAPPELER:
		if (arg >= 0 && arg < tel.n_journal)
			telephone_composer(tel.journal[arg].numero);
		break;
	case ACT_OUVRIR:
		if (arg >= 0 && arg < tel.n_journal && tel.journal[arg].numero[0]) {
			snprintf(tel.numero, sizeof(tel.numero), "%s", tel.journal[arg].numero);
			tel.numero_depuis = P_JOURNAL;
			struct zc_colonnes k;
			if (!large(&k) && !tel.rendu)
				zmc_go(P_NUMERO, 1);	/* en deux volets : à droite, dans la même page */
		}
		break;
	case ACT_TUILE:
		if (arg >= 0 && arg < tel.n_rapides)
			telephone_composer(tel.rapides[arg].numero);
		break;
	case ACT_TUILE_PLUS:
		lancer("ztcontacts", NULL, NULL);	/* l'appel rapide se pose depuis la fiche */
		break;
	case ACT_MENU:
		if (tel.menu_rapide >= 0) {
			int r = tel.menu_rapide;
			tel.menu_rapide = -1;
			if (r < tel.n_rapides && arg == 0) {
				zct_rapide_retirer(tel.t, tel.rapides[r].rang);
				telephone_recharger();
			}
		} else if (tel.menu_pour >= 0 && tel.menu_pour < tel.n_journal) {
			const char *n = tel.journal[tel.menu_pour].numero;
			tel.menu_pour = -1;
			if (arg == 0)
				telephone_composer(n);
			else if (arg == 1 && zct_composable(n))
				lancer("ztmessages", n, NULL);
			else if (arg == 2 && zct_composable(n)) {
				zct_rapide_poser(tel.t, 0, 0, n);
				telephone_recharger();
			} else if (arg == 3 && zct_composable(n))
				lancer("ztcontacts", "--add", n);
		}
		break;
	case ACT_MENU_FERMER:
		tel.menu_pour = tel.menu_rapide = -1;
		break;
	case ACT_CONTACTS:
		lancer("ztcontacts", NULL, NULL);
		break;
	case ACT_NUM_APPELER:
		telephone_composer(tel.numero);
		break;
	case ACT_NUM_SMS:
		if (zct_composable(tel.numero))
			lancer("ztmessages", tel.numero, NULL);
		break;
	case ACT_NUM_AJOUTER:
		if (zct_composable(tel.numero))
			lancer("ztcontacts", "--add", tel.numero);
		break;
	case ACT_NUM_RAPIDE:
		if (arg)
			zct_rapide_retirer(tel.t, arg);
		else if (zct_composable(tel.numero)) {
			struct zct_ligne f;
			/* relié à la fiche si le numéro en a une */
			if (zct_contact_du_numero(tel.t, tel.numero, &f) == ZCT_OK && f.numero_id) {
				struct zct_contact c;
				int64_t nid = 0;
				char k1[ZCT_CLE], k2[ZCT_CLE];
				zct_cle(k1, tel.numero, zct_indicatif(tel.t));
				if (zct_contact_lire(tel.t, f.id, &c) == ZCT_OK) {
					for (int i = 0; i < c.n_numeros && !nid; i++) {
						zct_cle(k2, c.numeros[i].numero, zct_indicatif(tel.t));
						if (!strcmp(k1, k2))
							nid = c.numeros[i].id;
					}
					zct_contact_liberer(&c);
				}
				zct_rapide_poser(tel.t, 0, nid ? nid : f.numero_id, NULL);
			} else {
				zct_rapide_poser(tel.t, 0, 0, tel.numero);
			}
		}
		telephone_recharger();
		break;
	}
}

bool telephone_tenir(int action, int arg)
{
	if (zmc.page == P_JOURNAL && (action == ACT_OUVRIR || action == ACT_RAPPELER) && tel.menu_pour < 0) {
		tel.menu_pour = arg;
		return true;
	}
	if (zmc.page == P_RAPIDE && action == ACT_TUILE && tel.menu_rapide < 0) {
		tel.menu_rapide = arg;
		return true;
	}
	if (zmc.page == P_CLAVIER && action == ACT_TOUCHE && !appel_en_cours()) {
		if (arg == '0') {
			ajouter_chiffre('+');	/* tenu, 0 donne le + d'un numéro de l'étranger */
			return true;
		}
		if (arg >= '2' && arg <= '9' && !tel.chiffres[0] && !tel.urgence_seule) {
			/* tenue, une touche de 2 à 9 sur un clavier vide : son appel rapide */
			struct zct_rapide r;
			if (zct_rapide_lire(tel.t, arg - '0', &r) == ZCT_OK) {
				zmc_haptic("click");
				telephone_composer(r.numero);
			} else {
				tel.note = "No speed dial on this key: set one from a contact";
			}
			return true;
		}
	}
	if (zmc.page == P_CLAVIER && action == ACT_EFFACER) {
		imei_oublier();
		tel.note = NULL;
		tel.chiffres[0] = 0;
		suggerer();
		return true;
	}
	return false;
}

void telephone_taper(const char *typed)
{
	if (zmc.page != P_CLAVIER && !(zmc.page == P_APPEL && appel_en_cours()))
		return;
	if (typed[0] == '\b')
		telephone_activer(ACT_EFFACER, 0);
	else if (typed[0] == '\n')
		telephone_activer(ACT_COMPOSER, 0);
	else if (isdigit((unsigned char)typed[0]) || typed[0] == '*' || typed[0] == '#' || typed[0] == '+')
		telephone_activer(ACT_TOUCHE, typed[0]);
}

static bool retour(void)
{
	if (tel.ecran_appel_seul || appel_en_cours() || tel.a.fini) {
		if (zmc.page == P_REPONSES) {
			zmc_go(P_APPEL, -1);
		}
		return true;	/* un appel ne se quitte pas par le geste */
	}
	if (tel.menu_pour >= 0 || tel.menu_rapide >= 0) {
		tel.menu_pour = tel.menu_rapide = -1;
		zmc_redraw();
		return true;
	}
	if (zmc.page == P_NUMERO) {
		zmc_go(tel.numero_depuis, -1);
		return true;
	}
	return false;
}

static void arrivee(int page)
{
	(void)page;
	zmc_pivot_changed();
	if (page == P_JOURNAL && zct_appel_manques_non_vus(tel.t))
		zct_appel_tout_vu(tel.t);	/* regardés : le point s'en va au prochain dessin */
}

/* ---- suivre, sans boucle ------------------------------------------------------------ */

static void modem_change(int fd, void *data)
{
	(void)data;
	if (!zct_modem_change(fd))
		return;
	if (imei_demande) {
		imei_lire();
		zmc_redraw();
	}
	appel_suivre();
}

static void base_change(int fd, void *data)
{
	(void)fd;
	(void)data;
	int ev = zct_evenements(tel.t);
	if (ev & ZCT_EV_DEPOT)
		zct_ranger(tel.t, NULL);
	if (ev & (ZCT_EV_BASE | ZCT_EV_DEPOT)) {
		photo_contact_oublier();
		telephone_recharger();
		suggerer();
		if (zmc.page != P_APPEL)
			zmc_redraw();
	}
}

void telephone_suivre(void)
{
	int fd = zct_modem_fd(NULL);
	if (fd >= 0)
		zmc_watch_fd(fd, modem_change, NULL);
	if (zct_fd(tel.t) >= 0)
		zmc_watch_fd(zct_fd(tel.t), base_change, NULL);
}

static void reponses_charger(void)
{
	static const char *const defaut[] = {
		"I can't talk now. I'll call you back.", "I'm in a meeting.", "On my way.", "Call me later, please.",
	};
	char p[400], l[160];
	tel.n_reponses = 0;
	snprintf(p, sizeof(p), "%s/.config/ztos/telephone/reponses", getenv("HOME") ? getenv("HOME") : "");
	FILE *f = fopen(p, "r");
	while (f && tel.n_reponses < 6 && fgets(l, sizeof(l), f)) {
		l[strcspn(l, "\r\n")] = 0;
		if (l[0] && l[0] != '#' && zct_utf8_valide(l))
			snprintf(tel.reponses[tel.n_reponses++], sizeof(tel.reponses[0]), "%.119s", l);
	}
	if (f)
		fclose(f);
	for (int i = 0; !tel.n_reponses && i < 4; i++)
		snprintf(tel.reponses[i], sizeof(tel.reponses[0]), "%s", defaut[i]);
	if (!tel.n_reponses)
		tel.n_reponses = 4;
}

bool telephone_init(const char *dossier)
{
	struct zct_options o = { .dossier = dossier };
	zc_init("telephonie");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
	int rc = zct_ouvrir(&tel.t, &o);
	if (rc != ZCT_OK && rc != ZCT_TROP_RECENTE)
		return false;
	telephone_recharger();
	reponses_charger();
	appel_debut_etat();
	return true;
}

const struct zmc_app telephone_appli = {
	.app_id = "ztphone", .title = "Phone", .caps = "PHONE",
	.render = rendre, .activate = telephone_activer, .back = retour, .text = telephone_taper,
	.hold = telephone_tenir, .arrived = arrivee, .safe_area = true,
};
