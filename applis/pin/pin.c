// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/pin : l'écran du code PIN de la carte SIM (maquette B5 ;
 * étude 06-contacts-telephone-pin, 3.4). Une page : « carte SIM », « code
 * PIN », l'opérateur et les essais restants, les astérisques et le pavé de
 * commun/zc-pin, « plus tard ».
 *
 * Remplace la page PAGE_SIM_PIN de Paramètres (correctifs 0116, 0127) ; les
 * règles de 0127 restent : jamais sur le verrouillage ni sur un appel (c'est
 * le shell qui en décide), toujours une issue (« plus tard », le geste
 * retour), l'écran s'en va de lui-même quand la carte ne demande plus rien.
 *
 * Le code : 4 à 8 chiffres (c'est la carte qui fixe sa longueur), validé par
 * la touche, jamais envoyé tout seul (trois essais avant le PUK). Il part sur
 * le tube de zmodemd (/run/zmodemd/pin) et il est effacé de la mémoire au
 * moment même ; il ne passe par aucun fichier ni aucun journal.
 *
 * Rien ne tourne au repos : l'état du modem est suivi par inotify ; une seule
 * minuterie, de 15 s, armée seulement pendant qu'un code est vérifié.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <string.h>
#include <unistd.h>
#include "pin.h"

#define ROUGE_TEXTE	0xE51400	/* maquette B5 : « code incorrect » */
#define GRIS_TEXTE	0x999999
#define ATTENTE_MS	15000		/* comme 0116 : sans réponse, l'écran le dit */
#define DEPART_MS	700		/* « carte déverrouillée » le temps de le lire */

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

struct pin_ecran pin_ecran;
struct zc_pin pin_pave;
static int fd_etat = -1;

/* Les emplacements (décision de x13alx, 2026-12-14 20 h 05) : quatre gris au
 * repos, puis un de plus à chaque chiffre du 5e au 8e, jamais plus de huit.
 * La pièce commune dessine max(n, min(max, 6)) : on lui donne max = le
 * nombre d'emplacements voulus, et on l'agrandit d'un juste avant un chiffre
 * qui dépasse. Le minimum reste à 4 (la touche ✓ grisée en dessous).
 * Quand commun/zc-pin.c prendra « au repos = min » (demande au shell 6),
 * ceci restera juste, et pourra partir. */
#define PIN_REPOS	4

static void emplacements(bool chiffre)
{
	int voulu = pin_pave.n > PIN_REPOS ? pin_pave.n : PIN_REPOS;
	if (chiffre && pin_pave.n == voulu && voulu < ZC_PIN_MAX)
		voulu++;
	pin_pave.max = voulu;
}

static bool toucher(int arg)
{
	emplacements(arg >= 0 && arg <= 9);
	bool envoi = zc_pin_touche(&pin_pave, arg);
	emplacements(false);
	return envoi;
}

static void partir(void)
{
	pin_ecran.parti = true;
	zc_pin_effacer(&pin_pave);
	zmc_every(0, NULL);
	zmc_quit();
}

static void depart_tick(void)
{
	partir();
}

/* « Free · 3 essais restants » : ce qui est connu, rien d'inventé. */
static void note_essais(void)
{
	const struct zct_modem *m = &pin_ecran.m;
	char essais[64] = "";
	if (m->sim_essais == 1)
		snprintf(essais, sizeof(essais), "%s", ZT_("1 attempt left"));
	else if (m->sim_essais >= 0)
		snprintf(essais, sizeof(essais), ZT_("%d attempts left"), m->sim_essais);
	if (m->operateur[0] && essais[0])
		snprintf(pin_ecran.note, sizeof(pin_ecran.note), "%s · %s", m->operateur, essais);
	else
		snprintf(pin_ecran.note, sizeof(pin_ecran.note), "%s", m->operateur[0] ? m->operateur : essais);
	pin_ecran.note_erreur = false;
}

static void note(const char *cle, bool erreur)
{
	snprintf(pin_ecran.note, sizeof(pin_ecran.note), "%s", ZT_(cle));
	pin_ecran.note_erreur = erreur;
}

/* L'état d'arrivée, hors de toute vérification. */
static enum pin_etat etat_de(const struct zct_modem *m)
{
	if (!m->present)
		return PIN_SANS_MODEM;
	if (!strcmp(m->sim, "pin"))
		return PIN_SAISIE;
	if (!strcmp(m->sim, "puk") || !strcmp(m->sim, "bloquee"))
		return PIN_PUK;
	return PIN_AUTRE;
}

int pin_appliquer(const struct zct_modem *m)
{
	struct pin_ecran *e = &pin_ecran;
	enum pin_etat avant = e->etat;
	bool demandait = !strcmp(e->m.sim, "pin");
	e->m = *m;

	if (e->etat == PIN_OUVERTE)
		return 0;	/* on s'en va déjà */
	if (e->etat == PIN_ATTENTE) {
		if (!m->present)
			return 0;	/* l'état se réécrit : attendre la suite */
		if (!strcmp(m->sim, "ready")) {
			zmc_every(DEPART_MS, depart_tick);
			e->etat = PIN_OUVERTE;
			e->avertir = false;
			note("SIM unlocked", false);
			zc_pin_effacer(&pin_pave);
			zmc_haptic("tap");
			return PIN_REDESSINER;
		}
		if (strcmp(m->sim, "pin")) {
			zmc_every(0, NULL);
			e->etat = etat_de(m);
			zc_pin_effacer(&pin_pave);
			if (e->etat == PIN_PUK) {
				note("The card is blocked.", true);
				return PIN_REDESSINER;
			}
			return PIN_PARTIR;
		}
		if (!strcmp(m->sim_pin, "envoye")) {
			e->vu_envoye = true;
			return 0;
		}
		bool moins = m->sim_essais >= 0 && e->essais_envoi >= 0 && m->sim_essais < e->essais_envoi;
		if ((e->vu_envoye && !strcmp(m->sim_pin, "faux")) || moins) {
			zmc_every(0, NULL);
			e->etat = PIN_SAISIE;
			char t[160];
			if (m->sim_essais == 1)
				snprintf(t, sizeof(t), "%s", ZT_("wrong code · 1 attempt left"));
			else if (m->sim_essais >= 0)
				snprintf(t, sizeof(t), ZT_("wrong code · %d attempts left"), m->sim_essais);
			else
				snprintf(t, sizeof(t), "%s", ZT_("wrong code"));
			snprintf(e->note, sizeof(e->note), "%s", t);
			e->note_erreur = true;
			e->avertir = true;
			zmc_haptic("heavy");
			return PIN_REDESSINER | PIN_REFUSER;
		}
		if (e->vu_envoye && !strcmp(m->sim_pin, "refuse")) {
			/* zmodemd ne l'a pas donné à la carte : aucun essai perdu */
			zmc_every(0, NULL);
			e->etat = PIN_SAISIE;
			zc_pin_effacer(&pin_pave);
			note("The modem did not take the code. No attempt was used.", true);
			return PIN_REDESSINER;
		}
		return 0;
	}

	enum pin_etat nouveau = etat_de(m);
	/* la carte demandait et ne demande plus : l'écran a fini (0127) */
	if (avant == PIN_SAISIE && demandait && nouveau != PIN_SAISIE && nouveau != PIN_PUK && m->present)
		return PIN_PARTIR;
	e->etat = nouveau;
	if (nouveau == PIN_SAISIE) {
		if (!e->note_erreur)
			note_essais();
	} else if (nouveau == PIN_PUK) {
		zc_pin_effacer(&pin_pave);
		note("The card is blocked.", true);
	} else if (nouveau == PIN_SANS_MODEM) {
		note("The modem's daemon is not running.", false);
	} else {
		note("The card does not ask for a code.", false);
	}
	return PIN_REDESSINER;
}

static void appliquer_et_montrer(const struct zct_modem *m)
{
	int r = pin_appliquer(m);
	if (r & PIN_PARTIR) {
		partir();
		return;
	}
	if (r & PIN_REFUSER)
		zc_pin_refuser(&pin_pave);
	if (r & PIN_REDESSINER)
		zmc_redraw();
}

/* Le code part, et il est effacé à l'instant. Les astérisques restent
 * pleins pendant la vérification : la mémoire ne garde que leur nombre. */
static void envoyer(void)
{
	struct pin_ecran *e = &pin_ecran;
	struct zct_modem m;
	zct_modem_lire(&m, NULL);
	if (strcmp(m.sim, "pin")) {
		zc_pin_effacer(&pin_pave);
		appliquer_et_montrer(&m);
		return;
	}
	bool parti = zct_modem_pin(NULL, pin_pave.code);
	int n = pin_pave.n;
	explicit_bzero(pin_pave.code, sizeof(pin_pave.code));
	if (!parti) {
		zc_pin_effacer(&pin_pave);
		note("Modem unavailable. The code was not sent.", true);
		zmc_redraw();
		return;
	}
	memset(pin_pave.code, '*', (size_t)n);	/* le dessin compte, plus rien à lire */
	e->etat = PIN_ATTENTE;
	e->vu_envoye = false;
	e->essais_envoi = m.sim_essais;
	e->m = m;
	note("Checking…", false);
	zmc_every(ATTENTE_MS, pin_delai_ecoule);
	zmc_redraw();
}

void pin_delai_ecoule(void)
{
	zmc_every(0, NULL);
	if (pin_ecran.etat != PIN_ATTENTE)
		return;
	pin_ecran.etat = PIN_SAISIE;
	zc_pin_effacer(&pin_pave);
	note("No answer from the card. Try again.", true);
	zmc_redraw();
}

void pin_activer(int action, int arg)
{
	if (action == ACT_PLUS_TARD) {
		partir();
		return;
	}
	if (action == ACT_URGENCE) {
		const char *argv[] = { "ztphone", "--urgence", NULL };
		zc_lancer(argv);
		return;
	}
	if (action != ACT_PIN || pin_ecran.etat != PIN_SAISIE)
		return;
	if (arg >= 0 && arg <= 9)
		zmc_haptic("tick");
	if (pin_ecran.note_erreur && arg >= 0 && arg <= 9 && pin_pave.n == 0) {
		/* un nouveau code commence : l'erreur a été lue */
		note_essais();
	}
	if (toucher(arg))
		envoyer();
}

/* clavier matériel : les mêmes touches que zc_pin_texte, une à une, pour que
 * les emplacements suivent chaque chiffre */
static void taper(const char *typed)
{
	for (; pin_ecran.etat == PIN_SAISIE && typed && *typed; typed++) {
		int arg = -1;
		if (*typed >= '0' && *typed <= '9')
			arg = *typed - '0';
		else if (*typed == '\b' || *typed == 0x7f)
			arg = ZC_PIN_EFFACER;
		else if (*typed == '\n' || *typed == '\r')
			arg = ZC_PIN_VALIDER;
		if (arg >= 0 && toucher(arg)) {
			envoyer();
			return;
		}
	}
}

static void etat_change(int fd, void *data)
{
	(void)data;
	if (!zct_modem_change(fd))
		return;
	struct zct_modem m;
	zct_modem_lire(&m, NULL);
	appliquer_et_montrer(&m);
}

void pin_suivre(void)
{
	if (fd_etat >= 0)
		return;
	fd_etat = zct_modem_fd(NULL);
	if (fd_etat >= 0)
		zmc_watch_fd(fd_etat, etat_change, NULL);
}

void pin_init(void)
{
	struct zct_modem m;
	zc_init("pin");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
	zc_pin_init(&pin_pave, PIN_REPOS, PIN_REPOS, false, ACT_PIN);
	memset(&pin_ecran, 0, sizeof(pin_ecran));
	pin_ecran.essais_envoi = -1;
	zct_modem_lire(&m, NULL);
	pin_appliquer(&m);
}

/* ---- dessin ---------------------------------------------------------------- */

static void couleur(cairo_t *cr, uint32_t rgb)
{
	cairo_set_source_rgb(cr, ((rgb >> 16) & 255) / 255.0, ((rgb >> 8) & 255) / 255.0, (rgb & 255) / 255.0);
}

static double avertissement(cairo_t *cr, double y)
{
	double x = ZMC_MARGIN, l = zmc.width - 2 * ZMC_MARGIN;
	cairo_set_source_rgb(cr, 0.12, 0.12, 0.12);
	cairo_rectangle(cr, x, y, l, 56);
	cairo_fill(cr);
	couleur(cr, ROUGE_TEXTE);
	cairo_rectangle(cr, x, y, 4, 56);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 0.8, 0.8, 0.8);
	double h = zmc_text(cr, "After 3 wrong codes, the card asks for the PUK code from your operator.",
		FONT_REGULAR, 13, x + 16, y + 9, l - 28);
	return y + (h + 18 > 56 ? h + 18 : 56);
}

static double render(cairo_t *cr, int page)
{
	(void)page;
	struct pin_ecran *e = &pin_ecran;
	double x = ZMC_MARGIN, l = zmc.width - 2 * ZMC_MARGIN;
	double y = zmc_header(cr, e->etat == PIN_PUK ? "SIM blocked" : "PIN code");

	couleur(cr, e->note_erreur ? ROUGE_TEXTE : GRIS_TEXTE);
	y += zmc_text_raw(cr, e->note, FONT_REGULAR, 14, x, y, l) + 18;

	if (e->etat == PIN_SAISIE || e->etat == PIN_ATTENTE || e->etat == PIN_OUVERTE) {
		if (e->avertir)
			y = avertissement(cr, y) + 18;
		emplacements(false);	/* après un refus ou un effacement : 4 */
		y = zc_pin_dessiner(cr, &pin_pave, y) + 6;
	} else {
		const char *texte = e->etat == PIN_PUK ?
			"The card asks for its PUK code, which only your operator can give. This phone cannot take it yet: "
			"put the card in another phone, or ask your operator." :
			e->etat == PIN_SANS_MODEM ?
			"Without the modem's daemon (zmodemd), the card cannot be asked for its code." :
			"There is nothing to type: the card is open, or not there.";
		cairo_set_source_rgb(cr, 0.8, 0.8, 0.8);
		y += zmc_text(cr, texte, FONT_REGULAR, 15, x, y, l) + 18;
	}

	/* la barre du bas : « plus tard » à gauche, toujours là */
	double h = 48;
	cairo_set_source_rgb(cr, 0.73, 0.73, 0.73);
	zmc_text_line(cr, e->etat == PIN_SAISIE || e->etat == PIN_ATTENTE ? "later" : "close",
		FONT_REGULAR, 15, x + 4, y + 14, l / 2);
	zmc_add_hit(x, y, l / 2, h, ACT_PLUS_TARD, 0);
	/* les urgences, toujours (zmodemd les accepte quel que soit l'état de la carte) */
	cairo_set_source_rgb(cr, 0.9, 0.08, 0);
	double uw = zmc_text_width("emergency call", FONT_REGULAR, 15);
	zmc_text_line(cr, "emergency call", FONT_REGULAR, 15, x + l - uw - 4, y + 14, l / 2);
	zmc_add_hit(x + l / 2, y, l / 2, h, ACT_URGENCE, 0);
	return y + h + 8;
}

static void overlay(int page)
{
	(void)page;
	zc_pin_overlay(&pin_pave);
}

static bool back(void)
{
	zc_pin_effacer(&pin_pave);
	return false;	/* le geste retour ferme, comme « plus tard » */
}

const struct zmc_app pin_appli = {
	.app_id = "ztpin", .title = "SIM PIN", .caps = "SIM CARD",
	.render = render, .activate = pin_activer, .back = back, .text = taper,
	.overlay = overlay, .fixed = true,
};
