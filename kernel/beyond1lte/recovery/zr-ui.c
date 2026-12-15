// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * zrecovery: the six screens. Sizes and colours are those of the mock-ups
 * (docs/recovery/maquettes), in units of a 390-wide screen.
 */
#include <ctype.h>
#include <stdio.h>
#include <string.h>

#include "zr.h"

#define BLACK	0x000000
#define WHITE	0xffffff
#define ACCENT	0x0e7c86
#define RED	0x8a1f1f
#define RED_DIM	0x3a1515
#define GREY_T	0x2b2b2b	/* tiles */
#define GREY_P	0x1a1a1a	/* panels */
#define GREY_L	0xb8b8b8	/* labels */
#define GREY_B	0xe6e6e6	/* body text */

/* motion, in milliseconds: a screen coming in, the switch sliding */
#define T_SCREEN	180
#define T_SWITCH	120

#define PAD	20.0f
/*
 * recovery 1.3: the first line (small label, battery) goes up into the band
 * of the camera hole, on its left only; the titles under it start below the
 * hole and its margin (1.2: 44).
 */
#define TOP	24.0f
#define INNER	(ZR_W - 2 * PAD)
/* the right edge of whatever is drawn in the band of the camera hole */
#define SAFE_R	(ZR_W - ZR_CUT_W - ZR_CUT_MARGIN)
/* the bottom band of the screens with the ring: buttons on its left, the ring on its right */
#define BAND	48.0f

struct style {
	int face;
	float size, lh, spacing;	/* lh 0: the font's own line height */
	uint32_t rgb;
};

static const struct style S_LABEL = { ZR_BOLD, 13, 0, 1, GREY_L };
static const struct style S_BODY = { ZR_REGULAR, 15, 1.5f, 0, GREY_B };
static const struct style S_BUTTON = { ZR_BOLD, 15, 0, 0, WHITE };
static const struct style S_NOTE = { ZR_REGULAR, 12, 0, 0, GREY_L };

enum align { LEFT, CENTER, RIGHT };

static float line_h(const struct style *st)
{
	return st->size * (st->lh > 0 ? st->lh : zr_line(st->face));
}

/*
 * Text wrapped at spaces into a column; with by_char, anywhere (log lines).
 * Draws when c is not NULL; returns the height used.
 */
static float text_box(struct zr_canvas *c, float x, float y, float w, const struct style *st,
		      const char *s, enum align al, int by_char)
{
	const float lh = line_h(st), natural = st->size * zr_line(st->face);
	const float base = (lh - natural) / 2 + zr_ascent(st->face, st->size);
	float used = 0;

	while (*s) {
		const char *end = s, *best = NULL;
		float lw;

		for (;;) {
			const char *next = end;

			if (!*next)
				break;
			if (by_char) {
				do
					next++;
				while ((*next & 0xc0) == 0x80);
			} else {
				while (*next && *next != ' ')
					next++;
			}
			if (best && zr_text_width(st->face, st->size, st->spacing, s, next - s) > w)
				break;
			best = end = next;
			if (!by_char)
				while (*end == ' ')
					end++;
		}
		if (!best)
			best = end = s + strlen(s);
		lw = zr_text_width(st->face, st->size, st->spacing, s, best - s) - st->spacing;
		if (c)
			zr_text(c, al == LEFT ? x : al == CENTER ? x + (w - lw) / 2 : x + w - lw, y + used + base,
				st->face, st->size, st->spacing, st->rgb, s, best - s);
		used += lh;
		s = end;
	}
	return used;
}

static float text(struct zr_canvas *c, float x, float y, float w, const struct style *st, const char *s)
{
	return text_box(c, x, y, w, st, s, LEFT, 0);
}

static void hot(struct zr_ui *ui, float x, float y, float w, float h, int id)
{
	if (ui->hots < ZR_MAX_HOT)
		ui->hot[ui->hots++] = (struct zr_hot){ x, y, w, h, id };
}

/* A button: filled with bg, or framed in white when bg is BLACK. */
static void button(struct zr_ui *ui, struct zr_canvas *c, float x, float y, float w, float h,
		   uint32_t bg, uint32_t fg, const char *label, int id)
{
	struct style st = S_BUTTON;

	st.rgb = fg;
	if (bg == BLACK)
		zr_frame(c, x, y, w, h, 2, WHITE);
	else
		zr_fill(c, x, y, w, h, bg);
	text_box(c, x, y + (h - line_h(&st)) / 2, w, &st, label, CENTER, 0);
	if (id >= 0)
		hot(ui, x, y, w, h, id);
}

static void upper(char *dst, size_t size, const char *src)
{
	size_t i = 0;

	for (; src[i] && i + 1 < size; i++)
		dst[i] = (char)toupper((unsigned char)src[i]);
	dst[i] = 0;
}

static void title_of(const struct zr_ui *ui, char *buf, size_t size)
{
	if (ui->ops->version)
		snprintf(buf, size, "ztOS %s recovery", ui->ops->version);
	else
		snprintf(buf, size, "ztOS recovery");
}

/* The small "ZTOS 0.5.2 RECOVERY" line and a light title under it; returns the y below. */
static float header(struct zr_ui *ui, struct zr_canvas *c, const char *title, float size, float lh)
{
	const struct style st = { ZR_LIGHT, size, lh, 0, WHITE };
	char name[48], up[48];
	float y = TOP;

	title_of(ui, name, sizeof(name));
	upper(up, sizeof(up), name);
	y += text(c, PAD, y, INNER, &S_LABEL, up) + 4;
	return y + text(c, PAD, y, INNER, &st, title);
}

/* Top of every screen, left of the camera hole: the battery level, a "+" in front while it charges. */
static void battery_mark(struct zr_ui *ui, struct zr_canvas *c)
{
	int percent, ma;
	char v[16];
	float w;

	if (!ui->ops->battery || !ui->ops->battery(ui->ops->ctx, &percent, &ma))
		return;
	snprintf(v, sizeof(v), "%s%d %%", ma > 0 ? "+ " : "", percent);
	w = zr_text_width(S_LABEL.face, S_LABEL.size, S_LABEL.spacing, v, strlen(v));
	zr_text(c, SAFE_R - w, TOP + zr_ascent(S_LABEL.face, S_LABEL.size), S_LABEL.face, S_LABEL.size, S_LABEL.spacing,
		percent <= 15 && ma <= 0 ? RED : GREY_L, v, strlen(v));
}

/* ---- 1. language ---- */

enum { ID_OK = 100 };

static void draw_lang(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct style title = { ZR_LIGHT, 22, 0, 0, WHITE };
	const float w = 270, pad = 18, row = 44, iw = w - 2 * pad;
	const float h = pad + line_h(&title) + 14 + 7 * row + 6 * 2 + 14 + row + pad;
	const float x = (ZR_W - w) / 2, top = (zr_height(c) - h) / 2;
	struct style st = { ZR_REGULAR, 16, 0, 0, WHITE };
	float y = top + pad;

	zr_fill(c, x, top, w, h, GREY_P);
	y += text(c, x + pad, y, iw, &title, "Choose language") + 14;
	zr_frame(c, x + pad, y, iw, row, 2, WHITE);
	text(c, x + pad + 12, y + (row - line_h(&st)) / 2, iw - 24, &st, zr_lang_names[ui->lang]);
	zr_icon(c, ZR_ICON_UP, x + pad + iw - 12 - 16, y + (row - 16) / 2, 16, 2, WHITE);
	y += row + 2;
	for (int l = 0; l < ZR_LANGS; l++, y += row + 2) {
		const int on = l == (int)ui->lang;

		st.face = on ? ZR_BOLD : ZR_REGULAR;
		st.rgb = on ? WHITE : BLACK;
		zr_fill(c, x + pad, y, iw, row, on ? ACCENT : WHITE);
		text(c, x + pad + 12, y + (row - line_h(&st)) / 2, iw - 24, &st, zr_lang_names[l]);
		hot(ui, x + pad, y, iw, row, l);
	}
	y += 14 - 2;
	button(ui, c, x + pad, y, iw, row, ACCENT, WHITE, "OK", ID_OK);
}

/* ---- 2. notice ---- */

enum { ID_LANG = 1, ID_CONTINUE };

static void two_buttons(struct zr_ui *ui, struct zr_canvas *c, float y, float h,
			const char *l1, uint32_t bg1, int id1, const char *l2, uint32_t bg2, uint32_t fg2, int id2)
{
	const float w = (INNER - 10) / 2;

	button(ui, c, PAD, y, w, h, bg1, WHITE, l1, id1);
	button(ui, c, PAD + w + 10, y, w, h, bg2, fg2, l2, id2);
}

static void draw_notice(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct style warn_t = { ZR_BOLD, 13, 0, 1, WHITE }, warn_b = { ZR_REGULAR, 14, 1.5f, 0, 0xf2dada };
	const char *warning = T("La réinstallation et la remise à zéro effacent des données, sans retour possible. Ces actions doivent être confirmées manuellement.");
	float y, bh;

	y = header(ui, c, T("vous avez démarré dans la partition recovery"), 34, 1.15f) + 18;
	y += text(c, PAD, y, INNER, &S_BODY, T("Ce n'est pas ztOS. C'est un petit système de secours, séparé, qui démarre même quand ztOS ne démarre plus.")) + 18;
	y += text(c, PAD, y, INNER, &S_LABEL, T("CE QU'ON PEUT Y FAIRE")) + 8;
	y += text(c, PAD, y, INNER, &S_BODY, T("Redémarrer ou éteindre le téléphone. Lire les journaux du dernier démarrage. Réinstaller ztOS. Remettre les données à zéro.")) + 18;
	bh = 14 + line_h(&warn_t) + 6 + text(NULL, 0, 0, INNER - 24, &warn_b, warning) + 14;
	zr_fill(c, PAD, y, INNER, bh, RED_DIM);
	text(c, PAD + 12, y + 14, INNER - 24, &warn_t, T("ATTENTION"));
	text(c, PAD + 12, y + 14 + line_h(&warn_t) + 6, INNER - 24, &warn_b, warning);
	two_buttons(ui, c, zr_height(c) - PAD - 48, 48, T("langue"), BLACK, ID_LANG, T("continuer"), ACCENT, WHITE, ID_CONTINUE);
}

/* ---- 3. home ---- */

enum { ID_RESTART, ID_POWEROFF, ID_DOWNLOAD, ID_LOGS, ID_REINSTALL, ID_RESET, ID_USB, ID_DEVICE, ID_CONSOLE };

static int info(const struct zr_ui *ui, enum zr_info what, char *buf, size_t size)
{
	buf[0] = 0;
	return ui->ops->info(ui->ops->ctx, what, ui->lang, buf, size) && buf[0];
}

static void row_texts(struct zr_canvas *c, float x, float y, float w, const char *name, const char *sub, uint32_t sub_rgb)
{
	const struct style n = { ZR_BOLD, 15, 0, 0, WHITE }, s = { ZR_REGULAR, 12, 0, 0, sub_rgb };

	y += text(c, x, y, w, &n, name) + 2;
	text(c, x, y, w, &s, sub);
}

static float row_texts_h(float w, const char *name, const char *sub)
{
	const struct style n = { ZR_BOLD, 15, 0, 0, WHITE }, s = { ZR_REGULAR, 12, 0, 0, WHITE };

	return text(NULL, 0, 0, w, &n, name) + 2 + text(NULL, 0, 0, w, &s, sub);
}

/*
 * A switch on a grey row: knob on the right and teal when on. The knob
 * slides when it changes (its own starts / since: usb_ for the USB shell and
 * the confirmation, console_ for the console). Returns the height of the row.
 */
static float switch_row(struct zr_ui *ui, struct zr_canvas *c, float y, const char *name, const char *state,
			uint32_t state_rgb, int on, int id, int *starts, long *since)
{
	const float sx = PAD + INNER - 12 - 52;
	float sy, h, p = 1.0f;

	if (*starts) {
		*starts = 0;
		*since = ui->now;
	}
	if (ui->now - *since < T_SWITCH)
		p = (float)(ui->now - *since) / T_SWITCH;
	if (!on)
		p = 1.0f - p;		/* 0: knob on the left, 1: on the right */
	h = 28 + row_texts_h(INNER - 24 - 64, name, state);
	sy = y + (h - 26) / 2;
	zr_fill(c, PAD, y, INNER, h, GREY_P);
	row_texts(c, PAD + 12, y + 14, INNER - 24 - 64, name, state, state_rgb);
	if (p > 0.5f)
		zr_fill(c, sx, sy, 52, 26, ACCENT);
	zr_frame(c, sx, sy, 52, 26, 2, WHITE);
	zr_fill(c, sx + 4 + p * (52 - 8 - 12), sy + 4, 12, 18, WHITE);
	hot(ui, PAD, y, INNER, h, id);
	return h;
}

/*
 * The serial console of ztOS: a switch only when the data say on or off;
 * otherwise the same row, its state written, nothing to touch. The state is
 * the one read in the data, never the one asked.
 */
static float console_row(struct zr_ui *ui, struct zr_canvas *c, float y, int id)
{
	const char *name = T("console série de ztOS"), *state;
	uint32_t rgb = GREY_L;
	int failed = 0;
	const enum zr_console cs = ui->ops->console(ui->ops->ctx, &failed);
	float h;

	if (cs == ZR_CONSOLE_ON || cs == ZR_CONSOLE_OFF) {
		/* the knob slides when the state read changes, not when the finger asks */
		if ((ui->console_shown == ZR_CONSOLE_ON || ui->console_shown == ZR_CONSOLE_OFF) && ui->console_shown != (int)cs)
			ui->console_starts = 1;
		ui->console_shown = cs;
		state = cs == ZR_CONSOLE_ON ? T("allumée : connexion par le câble USB au démarrage de ztOS") : T("éteinte (par défaut)");
		if (failed) {
			state = T("pas modifiée (détails : /run/zrecovery-travail.log)");
			rgb = 0xf0b46a;
		}
		return switch_row(ui, c, y, name, state, rgb, cs == ZR_CONSOLE_ON, id, &ui->console_starts, &ui->console_since);
	}
	if (cs != ZR_CONSOLE_BUSY)
		ui->console_shown = cs;
	state = cs == ZR_CONSOLE_BUSY ? T("modification...") :
		cs == ZR_CONSOLE_NO_DATA ? T("aucune donnée de ztOS : rien à régler") :
		cs == ZR_CONSOLE_NEVER_STARTED ? T("ztOS n'a pas encore démarré sur ces données : rien à régler") :
		T("état illisible : rien à régler");
	if (failed && cs != ZR_CONSOLE_BUSY)
		rgb = 0xf0b46a;
	h = 28 + row_texts_h(INNER - 24 - 64, name, state);
	zr_fill(c, PAD, y, INNER, h, GREY_P);
	row_texts(c, PAD + 12, y + 14, INNER - 24 - 64, name, state, rgb);
	return h;
}

static void draw_home(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct {
		enum zr_icon icon;
		uint32_t bg;
		const char *name, *sub;
	} tiles[6] = {
		{ ZR_ICON_RESTART, ACCENT, T("redémarrer"), T("vers ztOS") },
		{ ZR_ICON_POWER, ACCENT, T("éteindre"), T("arrêt complet") },
		{ ZR_ICON_DOWNLOAD, GREY_T, T("téléchargement"), T("pour Odin") },
		{ ZR_ICON_LOGS, GREY_T, T("journaux"), T("dernier démarrage") },
		{ ZR_ICON_INSTALL, GREY_T, T("réinstaller ztOS"), T("depuis le PC, par USB") },
		{ ZR_ICON_TRASH, RED, T("remise à zéro"), T("efface les données") },
	};
	const struct style big = { ZR_LIGHT, 40, 1.1f, 0, WHITE }, sub = { ZR_REGULAR, 13, 0, 0, GREY_L };
	const float tw = (INNER - 10) / 2;
	char a[64], b[64], line[160];
	float y = TOP, h, foot;

	if (info(ui, ZR_I_BRAND, a, sizeof(a)) && info(ui, ZR_I_MODEL, b, sizeof(b))) {
		snprintf(line, sizeof(line), "%s %s", a, b);
		upper(a, sizeof(a), line);
		y += text(c, PAD, y, INNER, &S_LABEL, a) + 4;
	}
	title_of(ui, line, sizeof(line));
	y += text(c, PAD, y, INNER, &big, line) + 4;
	if (ui->ops->version) {
		snprintf(line, sizeof(line), "%s",
			 ui->ops->version_from_system ? T("version lue dans le système installé") : T("dernière version connue"));
		if (ui->ops->kernel && ui->ops->kernel[0])
			snprintf(line + strlen(line), sizeof(line) - strlen(line), " · %s %s", T("noyau"), ui->ops->kernel);
		y += text(c, PAD, y, INNER, &sub, line);
	}
	y += 14;
	for (int i = 0; i < 6; i += 2) {
		h = 108;
		for (int j = i; j < i + 2; j++) {
			float need = 24 + 30 + row_texts_h(tw - 24, tiles[j].name, tiles[j].sub);

			if (need > h)
				h = need;
		}
		for (int j = i; j < i + 2; j++) {
			const float x = PAD + (j - i) * (tw + 10);

			zr_fill(c, x, y, tw, h, tiles[j].bg);
			zr_icon(c, tiles[j].icon, x + 12, y + 12, 30, 1.6f, WHITE);
			row_texts(c, x + 12, y + h - 12 - row_texts_h(tw - 24, tiles[j].name, tiles[j].sub), tw - 24,
				  tiles[j].name, tiles[j].sub, GREY_B);
			hot(ui, x, y, tw, h, ID_RESTART + j);
		}
		y += h + 10;
	}
	y += 4;
	/* USB shell switch: off when the recovery starts, unless ztOS asked for it
	 * (2026-12-14); the state its hook says, a change that did not take said */
	{
		const char *st = ui->usb_shell ? T("allumé") : T("éteint par défaut");
		uint32_t rgb = GREY_L;
		int failed = 0, on = ui->usb_shell;

		if (ui->ops->usb) {
			const int s = ui->ops->usb(ui->ops->ctx, &failed);

			on = s == 1;
			ui->usb_shell = on;
			st = s < 0 ? T("indisponible dans cette recovery") : on ? T("allumé") : T("éteint par défaut");
			if (s < 0 || failed) {
				rgb = 0xf0b46a;
				if (s >= 0)
					st = T("pas modifié (détails : /run/zrecovery-travail.log)");
			}
		}
		h = switch_row(ui, c, y, T("shell par USB"), st, rgb, on, ID_USB, &ui->usb_starts, &ui->usb_since);
	}
	y += h + 10;
	/* recovery 1.2: the serial console of ztOS, its mark in the data */
	if (ui->ops->console)
		y += console_row(ui, c, y, ID_CONSOLE) + 14;
	else
		y += 4;
	h = 28 + row_texts_h(INNER - 24 - 30, T("informations sur l'appareil"), T("détails techniques, lus sur le téléphone"));
	zr_fill(c, PAD, y, INNER, h, GREY_P);
	row_texts(c, PAD + 12, y + 14, INNER - 24 - 30, T("informations sur l'appareil"),
		  T("détails techniques, lus sur le téléphone"), GREY_L);
	zr_icon(c, ZR_ICON_NEXT, PAD + INNER - 12 - 18, y + (h - 18) / 2, 18, 2, WHITE);
	hot(ui, PAD, y, INNER, h, ID_DEVICE);

	foot = text(NULL, 0, 0, INNER, &S_NOTE, T("partitions trouvées par leur nom · EFS jamais écrit")) + 4 +
	       text(NULL, 0, 0, INNER, &S_NOTE, T("volume : se déplacer · marche : valider"));
	y = zr_height(c) - PAD - foot;
	y += text(c, PAD, y, INNER, &S_NOTE, T("partitions trouvées par leur nom · EFS jamais écrit")) + 4;
	text(c, PAD, y, INNER, &S_NOTE, T("volume : se déplacer · marche : valider"));
}

/* ---- 4. confirmation by a typed word ---- */

enum { ID_CANCEL = 1, ID_DO, ID_BACKSPACE, ID_KEEP, ID_KEY = 200 };

/* Letter rows by language; the word to type can always be typed with them. */
static const char *const keyboards[ZR_LANGS][3] = {
	[ZR_EN] = { "qwertyuiop", "asdfghjkl", "zxcvbnm" },
	[ZR_FR] = { "azertyuiop", "qsdfghjklm", "wxcvbn" },
	[ZR_DE] = { "qwertzuiop", "asdfghjklö", "yxcvbnm" },
	[ZR_IT] = { "qwertyuiop", "asdfghjkl", "zxcvbnm" },
	[ZR_ES] = { "qwertyuiop", "asdfghjklñ", "zxcvbnm" },
	[ZR_PT] = { "qwertyuiop", "asdfghjklç", "zxcvbnm" },
};

static size_t utf8_len(const char *s)
{
	size_t n = 1;

	while ((s[n] & 0xc0) == 0x80)
		n++;
	return n;
}

/* The idx-th letter of the keyboard, as a string in buf. */
static int key_letter(enum zr_lang lang, int idx, char *buf)
{
	for (int r = 0; r < 3; r++)
		for (const char *p = keyboards[lang][r]; *p; p += utf8_len(p), idx--)
			if (!idx) {
				memcpy(buf, p, utf8_len(p));
				buf[utf8_len(p)] = 0;
				return 1;
			}
	return 0;
}

/* the gaps between the blocks of the confirmation, at full size (units) */
#define GAPS(sw)	(98.0f + ((sw) ? 14.0f : 0.0f))

static void draw_confirm(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct style box = { ZR_REGULAR, 13, 0, 0, GREY_B }, label = { ZR_REGULAR, 13, 0, 0, GREY_L };
	const struct style typed = { ZR_REGULAR, 18, 0, 0, BLACK }, key = { ZR_REGULAR, 17, 0, 0, WHITE };
	const char *word = ui->reinstall ? T("installer") : T("effacer");
	const int complete = !strcmp(ui->word, word);
	const float kw = (INNER - 9 * 4) / 10, kh = 40;
	char line[96];
	float y, note_h;
	int n = 0;

	/* reinstalling over valid data: the switch says whether they stay (on by default) */
	const int choice = ui->reinstall && ui->data == ZR_DATA_VALID;
	const int both = !(choice && ui->keep_data);	/* reinstalling: userdata is written too (erased, or created) */
	const char *what;

	if (!ui->reinstall)
		what = T("Toutes les données de ztOS seront effacées : comptes, réglages, fichiers. Le système et la recovery restent en place.");
	else if (choice && ui->keep_data)
		what = T("ztOS sera installé depuis le PC, par le câble USB. Le système est remplacé. Vos données (comptes, réglages, fichiers) sont gardées.");
	else if (choice)
		what = T("ztOS sera installé depuis le PC, par le câble USB. Le système est remplacé. Vos données (comptes, réglages, fichiers) seront effacées, puis recréées vides après la copie du système.");
	else if (ui->data == ZR_DATA_NONE)
		what = T("ztOS sera installé depuis le PC, par le câble USB. Le système est remplacé. Aucune donnée de ztOS n'a été trouvée : elles seront créées, vides, après la copie du système.");
	else
		what = T("ztOS sera installé depuis le PC, par le câble USB. Le système est remplacé. Vos données (comptes, réglages, fichiers) sont gardées si elles existent, sinon elles sont créées.");
	const char *title = ui->reinstall ? T("réinstaller ztOS") : T("remise à zéro");
	const char *const facts[3] = {
		!ui->reinstall ? T("partition : USERDATA, trouvée par son nom")
		: both ? T("partitions : SYSTEM et USERDATA, trouvées par leur nom") : T("partition : SYSTEM, trouvée par son nom"),
		T("taille : vérifiée avant toute écriture"), T("EFS : non touché"),
	};
	const char *keep_name = T("garder mes données"), *keep_state = ui->keep_data
		? T("allumé : comptes, réglages et fichiers gardés") : T("éteint : données effacées après la copie du système");
	const char *note = T("Le bouton s'allume quand le mot est complet. Aucune action sans cette saisie.");
	const struct style big = { ZR_LIGHT, 40, 1.1f, 0, WHITE };
	float fh[3], box_h = 28 + 12, need, avail, k = 1.0f;
	char up[48];

	/* measured first: the gaps get closer only when the language needs the room (German, the switch shown) */
	title_of(ui, line, sizeof(line));
	upper(up, sizeof(up), line);
	snprintf(line, sizeof(line), "%s %s", T("pour confirmer, saisir le mot :"), word);
	for (int i = 0; i < 3; i++)
		box_h += fh[i] = text(NULL, 0, 0, INNER - 24, &box, facts[i]);
	note_h = text(NULL, 0, 0, INNER, &S_NOTE, note);
	need = TOP + text(NULL, 0, 0, INNER, &S_LABEL, up) + 4 + text(NULL, 0, 0, INNER, &big, title) +
	       text(NULL, 0, 0, INNER, &S_BODY, what) + (choice ? 28 + row_texts_h(INNER - 24 - 64, keep_name, keep_state) : 0) +
	       box_h + text(NULL, 0, 0, INNER, &label, line) + 48 + 48 + 3 * (kh + 4) + GAPS(choice);
	avail = zr_height(c) - PAD - note_h - 10;
	if (need > avail)
		k = 1.0f - (need - avail) / GAPS(choice);
	if (k < 0.35f)
		k = 0.35f;

	y = header(ui, c, title, 40, 1.1f) + 18 * k;
	y += text(c, PAD, y, INNER, &S_BODY, what) + 18 * k;
	if (choice)
		y += switch_row(ui, c, y, keep_name, keep_state, ui->keep_data ? GREY_L : 0xf0b46a, ui->keep_data, ID_KEEP,
				   &ui->usb_starts, &ui->usb_since) + 14 * k;
	zr_fill(c, PAD, y, INNER, box_h, GREY_P);
	y += 14;
	for (int i = 0; i < 3; i++)
		y += text(c, PAD + 12, y, INNER - 24, &box, facts[i]) + (i < 2 ? 6 : 14);
	/*
	 * recovery 1.3 (x13alx's choice C): what is typed and touched sits at the
	 * bottom, just above the note, under the thumb; the room left over goes
	 * between the box and the word to type. Never above the box: k already
	 * made the whole screen fit.
	 */
	{
		const float input_h = text(NULL, 0, 0, INNER, &label, line) + 8 * k + 48 + 18 * k + 48 + 18 * k + 3 * (kh + 4) - 4;
		const float bottom_y = zr_height(c) - PAD - note_h - 10 - input_h;

		y = bottom_y > y + 18 * k ? bottom_y : y + 18 * k;
	}
	y += text(c, PAD, y, INNER, &label, line) + 8 * k;
	zr_fill(c, PAD, y, INNER, 48, WHITE);
	text(c, PAD + 12, y + (48 - line_h(&typed)) / 2, INNER - 24, &typed, ui->word);
	y += 48 + 18 * k;
	two_buttons(ui, c, y, 48, T("annuler"), BLACK, ID_CANCEL, word, complete ? RED : RED_DIM,
		    complete ? WHITE : 0xc9a3a3, ID_DO);
	y += 48 + 18 * k;
	/* the keyboard: the phone has no other way to type the word */
	for (int r = 0; r < 3; r++) {
		const char *p = keyboards[ui->lang][r];
		int count = 0;
		float x;

		for (const char *q = p; *q; q += utf8_len(q))
			count++;
		x = PAD + (INNER - (count + (r == 2)) * (kw + 4) + 4 - (r == 2 ? kw * 0.5f : 0)) / 2;
		for (; *p; p += utf8_len(p), x += kw + 4, n++) {
			char s[8];

			memcpy(s, p, utf8_len(p));
			s[utf8_len(p)] = 0;
			zr_fill(c, x, y, kw, kh, GREY_T);
			text_box(c, x, y + (kh - line_h(&key)) / 2, kw, &key, s, CENTER, 0);
			hot(ui, x, y, kw, kh, ID_KEY + n);
		}
		if (r == 2) {
			zr_fill(c, x, y, kw * 1.5f, kh, GREY_T);
			zr_icon(c, ZR_ICON_BACKSPACE, x + (kw * 1.5f - 22) / 2, y + (kh - 22) / 2, 22, 1.6f, WHITE);
			hot(ui, x, y, kw * 1.5f, kh, ID_BACKSPACE);
		}
		y += kh + 4;
	}
	text(c, PAD, zr_height(c) - PAD - note_h, INNER, &S_NOTE, note);
}

/* ---- 7. a long action at work ---- */

enum { ID_W_RESTART = 1, ID_W_LOGS, ID_W_BACK, ID_W_RING, ID_W_CANCEL };
/* the log box keeps the same id on the logs screen and on the journal of the work */
enum { ID_COPY = 1, ID_BACK, ID_LOGBOX, ID_TAB = 10 };

#define T_SCAN	1800	/* one pass of the light over the mark, in ms */
#define RING	40.0f	/* the small ring in the top right corner, units */

/*
 * What the action says it is doing. Its script writes one line per step, the
 * step's code first (plan de construction, section 11): the screen shows the
 * step in the chosen language, never the script's own text.
 */
static const char *work_step(struct zr_ui *ui, const char *line, char *detail, size_t size)
{
	int i = 0, n = 0;

	detail[0] = 0;
	if (!strncmp(line, "attente", 7))
		return ui->cancelling ? T("annulation") : T("en attente du PC");
	if (!strncmp(line, "verification", 12))
		return T("vérification");
	if (!strncmp(line, "effacement", 10))
		return T("effacement des données");
	if (sscanf(line, "ecriture %d %d", &i, &n) == 2 && i >= 0 && n > 0 && i <= n) {
		snprintf(detail, size, "%d / %d", i, n);
		return T("copie du système");
	}
	if (!strncmp(line, "relecture", 9))
		return T("vérification de la copie");
	if (!strncmp(line, "donnees-creees", 14))
		return T("création des données");
	if (!strncmp(line, "donnees-gardees", 15))
		return T("données gardées");
	return "";
}

/* The title of the action and where it is: the same words on the follow-up screen and over its journal. */
static void work_status(struct zr_ui *ui, enum zr_job job, const char *line, const char **what, const char **now,
			char *detail, size_t size)
{
	const int fresh = ui->reinstall && !ui->ops->version_from_system;	/* no ztOS found: a first installation */

	detail[0] = 0;
	if (job == ZR_JOB_FAILED) {
		*what = T("échec");
		*now = T("Rien de plus n'a été écrit. Les journaux disent pourquoi.");
	} else if (job != ZR_JOB_RUNNING) {
		*what = !ui->reinstall ? T("remise à zéro terminée") :
			fresh ? T("installation terminée") : T("réinstallation terminée");
		*now = "";
	} else {
		*what = !ui->reinstall ? T("remise à zéro") : fresh ? T("installation de ztOS") : T("réinstallation de ztOS");
		if (ui->from_pc)	/* 2026-12-14: started from the PC, followed here */
			*what = ui->from_pc == 1 ? T("installation depuis le PC, en gardant les données") : T("installation depuis le PC");
		*now = work_step(ui, line, detail, size);
	}
}

/*
 * The ring in the bottom right corner, under the thumb, there all through the
 * action (recovery 1.3; 1.2: top right): a prompt in it opens the journal of
 * the work, an arrow in it comes back, at the same place. Centred in the
 * bottom band; the target is larger than the ring, for the finger.
 */
static void ring(struct zr_ui *ui, struct zr_canvas *c, enum zr_icon icon)
{
	const float x = ZR_W - PAD - RING, y = zr_height(c) - PAD - BAND + (BAND - RING) / 2;

	zr_icon(c, icon, x, y, RING, 1.3f, GREY_B);
	hot(ui, x - 8, y - 8, RING + 16, RING + 16, ID_W_RING);
}

/* waiting for the PC, nothing received yet: the only moment the reinstallation can be called off */
static int can_cancel(const struct zr_ui *ui, enum zr_job job, const char *line)
{
	/* started from the PC: not this screen's to call off (2026-12-14) */
	return job == ZR_JOB_RUNNING && ui->reinstall && !ui->cancelling && !ui->from_pc && !strncmp(line, "attente", 7);
}

static void draw_work(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct style title = { ZR_LIGHT, 26, 1.15f, 0, WHITE }, step = { ZR_REGULAR, 16, 1.4f, 0, GREY_B };
	const struct style mono = { ZR_MONO, 13, 0, 0, GREY_L }, warn = { ZR_BOLD, 13, 0, 0, GREY_L };
	char line[160], detail[32];
	const enum zr_job job = ui->ops->job(ui->ops->ctx, line, sizeof(line));
	const float lw = 132, lh = zr_logo_height(lw), lx = (ZR_W - lw) / 2;
	const float ly = zr_height(c) * 0.36f - lh / 2;
	const char *what, *now;
	float y = ly + lh + 34;

	/* the mark: dim, with a light passing over it while the action runs */
	if (job == ZR_JOB_RUNNING) {
		const float t = (float)(ui->now % T_SCAN) / T_SCAN, band = lh * 0.34f;
		const float cy = ly - band + t * (lh + 2 * band);

		zr_logo(c, lx, ly, lw, 0x3a3a3a);
		/* the light: brightest in its middle, fading out on both sides */
		for (int i = 1; i <= 8; i++) {
			const float k = 1.0f - (i - 1) / 8.0f, v = 0x3a + (0xff - 0x3a) * (i / 8.0f) * (i / 8.0f);
			const uint32_t g = (uint32_t)v;

			zr_clip(c, 0, cy - band * k / 2, ZR_W, band * k);
			zr_logo(c, lx, ly, lw, g << 16 | g << 8 | g);
			zr_unclip(c);
		}
	} else {
		zr_logo(c, lx, ly, lw, job == ZR_JOB_FAILED ? 0x3a3a3a : WHITE);
	}

	work_status(ui, job, line, &what, &now, detail, sizeof(detail));
	y += text_box(c, PAD, y, INNER, &title, what, CENTER, 0) + 10;
	if (now[0])
		y += text_box(c, PAD, y, INNER, &step, now, CENTER, 0) + 6;
	if (job == ZR_JOB_RUNNING && detail[0])
		text_box(c, PAD, y, INNER, &mono, detail, CENTER, 0);
	if (job == ZR_JOB_RUNNING && ui->reinstall && !ui->cancelling && !ui->from_pc && !strncmp(line, "attente", 7))
		text_box(c, PAD, y + 12, INNER, &S_NOTE, T("Branchez le téléphone au PC et lancez l'installation de ztOS depuis le PC. L'écriture commence quand le PC se connecte."), CENTER, 0);

	ring(ui, c, ZR_ICON_SHELL_RING);	/* the journal, whatever the state */
	if (job == ZR_JOB_RUNNING) {	/* no way out while it writes */
		const float band = zr_height(c) - PAD - BAND, wy = band + (BAND - line_h(&warn)) / 2;

		/* in the bottom band, beside the ring: centred on the screen, it never reaches it */
		text_box(c, PAD, wy, INNER, &warn, T("Ne pas éteindre le téléphone."), CENTER, 0);
		if (can_cancel(ui, job, line))
			button(ui, c, PAD, band - 14 - 48, INNER, 48, BLACK, WHITE, T("annuler"), ID_W_CANCEL);
	} else {
		/* the buttons share the bottom band with the ring, on its left */
		const float y = zr_height(c) - PAD - BAND, w = INNER - RING - 12, half = (w - 10) / 2;

		if (job == ZR_JOB_FAILED) {
			button(ui, c, PAD, y, half, BAND, BLACK, WHITE, T("journaux"), ID_W_LOGS);
			button(ui, c, PAD + half + 10, y, half, BAND, BLACK, WHITE, T("retour"), ID_W_BACK);
		} else if (ui->reinstall) {	/* installed: nothing else to do here than to start it */
			button(ui, c, PAD, y, w, BAND, BLACK, WHITE, T("redémarrer"), ID_W_RESTART);
		} else {		/* reset: the menu is still of use (reinstalling, for one) */
			button(ui, c, PAD, y, half, BAND, BLACK, WHITE, T("retour"), ID_W_BACK);
			button(ui, c, PAD + half + 10, y, half, BAND, BLACK, WHITE, T("redémarrer"), ID_W_RESTART);
		}
	}
}

/* ---- 5. logs ---- */

#define LOG_STEP	112.0f	/* one press of a volume key: about five lines */

/*
 * A log in its dark box, y to y + bh: wrapped anywhere, scrolled by the
 * finger and the keys, a mark on the right showing where we are. With follow,
 * it stays on its last line while it grows.
 */
static void log_box(struct zr_ui *ui, struct zr_canvas *c, float y, float bh, const struct zr_log_line *lines, size_t n)
{
	struct style mono = { ZR_MONO, 12, 1.45f, 0, 0xd6d6d6 };
	float used = 0, total = 0;

	zr_fill(c, PAD, y, INNER, bh, 0x0e0e0e);
	for (size_t i = 0; i < n; i++)
		total += text_box(NULL, 0, 0, INNER - 24 - 6, &mono, lines[i].text, LEFT, 1) + 5;
	ui->scroll_max = total - 5 > bh - 24 ? total - 5 - (bh - 24) : 0;
	if (ui->follow)
		ui->scroll = ui->scroll_max;
	if (ui->scroll > ui->scroll_max)
		ui->scroll = ui->scroll_max;
	if (ui->scroll < 0)
		ui->scroll = 0;
	if (!n) {
		const struct style none = { ZR_REGULAR, 13, 0, 0, 0x8f8f8f };

		text(c, PAD + 12, y + 12, INNER - 24, &none, T("aucun journal trouvé"));
	}
	zr_clip(c, PAD, y + 6, INNER, bh - 12);
	for (size_t i = 0; i < n; i++) {
		const float ly = y + 12 + used - ui->scroll;
		const float h = text_box(NULL, 0, 0, INNER - 24 - 6, &mono, lines[i].text, LEFT, 1);

		mono.rgb = lines[i].warn ? 0xf0b46a : 0xd6d6d6;
		if (ly + h > y && ly < y + bh)
			text_box(c, PAD + 12, ly, INNER - 24 - 6, &mono, lines[i].text, LEFT, 1);
		used += h + 5;
	}
	zr_unclip(c);
	if (ui->scroll_max > 0) {	/* where we are in the log */
		const float track = bh - 12, thumb = track * (bh - 24) / (total - 5);

		zr_fill(c, PAD + INNER - 6, y + 6 + (track - thumb) * ui->scroll / ui->scroll_max, 3, thumb, 0x5a5a5a);
	}
	if (ui->scrolling)
		zr_frame(c, PAD, y, INNER, bh, 2, ACCENT);
	hot(ui, PAD, y, INNER, bh, ID_LOGBOX);
}

static void draw_logs(struct zr_ui *ui, struct zr_canvas *c)
{
	const char *const tabs[ZR_LOG_TABS] = { T("noyau"), T("système"), T("plantage") };
	const struct zr_log_line *lines = NULL;
	float y, x = PAD, bottom = zr_height(c) - PAD - 48;
	size_t n;

	/* recovery 1.3: the common header (1.2: the small label on the right, where the battery and the camera hole are) */
	y = header(ui, c, T("journaux"), 30, 1.1f) + 14;
	for (int t = 0; t < ZR_LOG_TABS; t++) {
		const struct style st = { ZR_LIGHT, 18, 0, 0, t == (int)ui->tab ? WHITE : 0x8f8f8f };
		const float w = zr_text_width(ZR_LIGHT, 18, 0, tabs[t], strlen(tabs[t]));

		text(c, x, y, w + 1, &st, tabs[t]);
		if (t == (int)ui->tab)
			zr_fill(c, x, y + line_h(&st) + 4, w, 3, ACCENT);
		hot(ui, x - 6, y - 6, w + 12, line_h(&st) + 7 + 12, ID_TAB + t);
		x += w + 18;
	}
	y += 18 * zr_line(ZR_LIGHT) + 7 + 14;
	n = ui->ops->log(ui->ops->ctx, ui->tab, &lines);
	log_box(ui, c, y, bottom - 14 - y, lines, n);
	/* 2026-12-14: "copy over USB" taken away (no PC listening: it could not succeed) */
	button(ui, c, PAD, bottom, INNER, 48, BLACK, WHITE, T("retour"), ID_BACK);
}

/* ---- 8. the journal of the work, while it goes on ---- */

static void draw_worklog(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct style big = { ZR_LIGHT, 30, 1.1f, 0, WHITE }, sub = { ZR_REGULAR, 14, 0, 0, GREY_L };
	const struct zr_log_line *lines = NULL;
	char line[160], detail[32], now_line[200];
	const enum zr_job job = ui->ops->job(ui->ops->ctx, line, sizeof(line));
	const char *what, *now;
	float y = TOP;
	size_t n = 0;

	work_status(ui, job, line, &what, &now, detail, sizeof(detail));
	ring(ui, c, ZR_ICON_BACK_RING);
	/* the title starts in the band of the camera hole: it stays on its left */
	y += text(c, PAD, y, SAFE_R - PAD, &big,
		  ui->reinstall ? T("journal de l'installation") : T("journal de la remise à zéro")) + 6;
	/* where the work is, in the same words as the follow-up screen */
	snprintf(now_line, sizeof(now_line), "%s%s%s%s%s", what, now[0] ? " · " : "", now, detail[0] ? " · " : "", detail);
	y += text(c, PAD, y, INNER, &sub, now_line) + 14;
	if (ui->ops->worklog)
		n = ui->ops->worklog(ui->ops->ctx, &lines);
	/* the bottom band is the ring's, where it was on the follow-up screen */
	log_box(ui, c, y, zr_height(c) - PAD - BAND - 14 - y, lines, n);
}

/* ---- 6. device information ---- */

static void draw_device(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct {
		enum zr_info what;
		const char *label;
	} rows[] = {
		{ ZR_I_BRAND, T("marque") }, { ZR_I_MODEL, T("modèle") }, { ZR_I_VARIANT, T("déclinaison") },
		{ ZR_I_CODENAME, T("nom de code") }, { ZR_I_SERIAL, T("numéro de série") }, { ZR_I_IMEI, "IMEI" },
		{ ZR_I_CPU, T("processeur") }, { ZR_I_GPU, T("puce graphique") }, { ZR_I_MEMORY_GB, T("mémoire vive") },
		{ ZR_I_STORAGE, T("stockage") }, { ZR_I_PMIC, T("alimentation") },
		{ ZR_I_CHARGER, T("charge, USB-C, vibreur") }, { ZR_I_WIFI, "Wi-Fi" }, { ZR_I_BT, "Bluetooth" },
		{ ZR_I_MODEM, T("modem") },
		/* recovery 1.3: the modem, read without starting it */
		{ ZR_I_MODEM_FW, T("micrologiciel du modem") }, { ZR_I_BOARD_REV, T("révision de la carte") },
		{ ZR_I_MODEM_PARTS, T("partitions du modem (Mio)") }, { ZR_I_NV, T("copie du NV") },
		{ ZR_I_COUNT, T("batterie") }, { ZR_I_COUNT + 1, T("version de la recovery") },
	};
	enum { N = sizeof(rows) / sizeof(rows[0]) };
	const char *note = T("Valeurs reconnues par la recovery à la lecture du système. Le numéro de série et l'IMEI ne sont jamais copiés dans les journaux.");
	struct style lab = { ZR_REGULAR, 13, 0, 0, GREY_L }, val = { ZR_BOLD, 13, 0, 0, WHITE };
	float y = header(ui, c, T("informations sur l'appareil"), 30, 1.15f) + 14, gap = 6, avail, total;
	char v[N][96];

	for (size_t i = 0; i < N; i++) {
		if (rows[i].what == ZR_I_COUNT + 1) {
			snprintf(v[i], sizeof(v[i]), "%s %s", ZR_RECOVERY_NAME, ZR_RECOVERY_VERSION);
		} else if (rows[i].what == ZR_I_COUNT) {
			int percent, ma;

			/* the current too: what the recovery itself draws is in plain sight */
			if (!ui->ops->battery || !ui->ops->battery(ui->ops->ctx, &percent, &ma))
				snprintf(v[i], sizeof(v[i]), "%s", T("non lu"));
			else
				snprintf(v[i], sizeof(v[i]), "%d %% · %s%d mA", percent, ma > 0 ? "+" : ma < 0 ? "-" : "", ma < 0 ? -ma : ma);
		} else if (!info(ui, rows[i].what, v[i], sizeof(v[i])))
			snprintf(v[i], sizeof(v[i]), "%s", T("non lu"));
		else if (rows[i].what == ZR_I_MEMORY_GB)
			snprintf(v[i] + strlen(v[i]), sizeof(v[i]) - strlen(v[i]), " %s", T("Go"));
	}
	/*
	 * recovery 1.3: four rows more (the modem). Measured first: the rows get
	 * closer only when the language needs the room (gap 6 down to 2), then
	 * the text gets smaller (13 to 12), so that the note and "retour" stay clear.
	 */
	avail = zr_height(c) - PAD - 48 - 14 - text(NULL, 0, 0, INNER, &S_NOTE, note) - 14 - y;
	for (int pass = 0; pass < 3; pass++) {
		total = 0;
		for (size_t i = 0; i < N; i++) {
			const float lw = zr_text_width(lab.face, lab.size, 0, rows[i].label, strlen(rows[i].label));

			total += text_box(NULL, 0, 0, INNER - lw - 12, &val, v[i], RIGHT, 0) + 2 * gap + 1;
		}
		if (total <= avail)
			break;
		if (pass == 0) {
			gap = 6 - (total - avail) / (2 * N);
			if (gap < 2)
				gap = 2;
		} else {
			lab.size = val.size = 12;
		}
	}
	for (size_t i = 0; i < N; i++) {
		const float lw = zr_text_width(lab.face, lab.size, 0, rows[i].label, strlen(rows[i].label));

		text(c, PAD, y + gap, lw + 1, &lab, rows[i].label);
		y += gap + text_box(c, PAD + lw + 12, y + gap, INNER - lw - 12, &val, v[i], RIGHT, 0) + gap;
		zr_fill(c, PAD, y, INNER, 1, GREY_T);
		y += 1;
	}
	y += 14;
	text(c, PAD, y, INNER, &S_NOTE, note);
	button(ui, c, PAD, zr_height(c) - PAD - 48, INNER, 48, BLACK, WHITE, T("retour"), ID_BACK);
}

/* ---- events ---- */

static void go(struct zr_ui *ui, enum zr_screen s)
{
	ui->screen_dir = s > ui->screen ? 1 : -1;
	ui->screen_starts = 1;
	ui->screen = s;
	ui->focus = 0;
	ui->word[0] = 0;
	ui->scroll = 0;
	ui->scrolling = 0;
	ui->pressed = -1;
	ui->follow = 0;
}

static void activate(struct zr_ui *ui, int id)
{
	const struct zr_ops *o = ui->ops;

	switch (ui->screen) {
	case ZR_S_LANG:
		if (id == ID_OK)
			go(ui, ZR_S_NOTICE);
		else if (id >= 0 && id < ZR_LANGS)
			ui->lang = id;
		break;
	case ZR_S_NOTICE:
		go(ui, id == ID_LANG ? ZR_S_LANG : ZR_S_HOME);
		break;
	case ZR_S_HOME:
		switch (id) {
		case ID_RESTART: o->action(o->ctx, ZR_ACT_RESTART); break;
		case ID_POWEROFF: o->action(o->ctx, ZR_ACT_POWEROFF); break;
		case ID_DOWNLOAD: o->action(o->ctx, ZR_ACT_DOWNLOAD); break;
		case ID_LOGS: ui->tab = ZR_LOG_KERNEL; go(ui, ZR_S_LOGS); break;
		case ID_REINSTALL:
			go(ui, ZR_S_CONFIRM);
			ui->reinstall = 1;
			/* read now, never written: the switch is offered only over valid data, on by default */
			ui->data = o->data ? o->data(o->ctx) : ZR_DATA_UNKNOWN;
			ui->keep_data = 1;
			break;
		case ID_RESET: go(ui, ZR_S_CONFIRM); ui->reinstall = 0; break;
		case ID_USB:
			if (o->usb) {
				/* 2026-12-14: asked from what the hook says, then shown as it says again */
				int failed;
				const int was = o->usb(o->ctx, &failed);

				if (was < 0)
					break;		/* no hook in this recovery: nothing to change */
				o->action(o->ctx, was ? ZR_ACT_USB_SHELL_OFF : ZR_ACT_USB_SHELL_ON);
				ui->usb_shell = o->usb(o->ctx, &failed) == 1;
				ui->usb_failed = failed;
				ui->usb_starts = ui->usb_shell != was;
				break;
			}
			ui->usb_shell = !ui->usb_shell;
			ui->usb_starts = 1;
			o->action(o->ctx, ui->usb_shell ? ZR_ACT_USB_SHELL_ON : ZR_ACT_USB_SHELL_OFF);
			break;
		case ID_DEVICE: go(ui, ZR_S_DEVICE); break;
		case ID_CONSOLE: {
			int failed;
			/* asked from what is in the data now; nothing while it is being changed or cannot be set */
			const enum zr_console cs = o->console ? o->console(o->ctx, &failed) : ZR_CONSOLE_UNKNOWN;

			if (cs == ZR_CONSOLE_ON || cs == ZR_CONSOLE_OFF)
				o->action(o->ctx, cs == ZR_CONSOLE_ON ? ZR_ACT_CONSOLE_OFF : ZR_ACT_CONSOLE_ON);
			break;
		}
		}
		break;
	case ZR_S_CONFIRM:
		if (id == ID_CANCEL) {
			go(ui, ZR_S_HOME);
		} else if (id == ID_DO) {
			if (!strcmp(ui->word, ui->reinstall ? T("installer") : T("effacer"))) {
				const int kind = ui->reinstall;

				/* the data are erased only when the screen said so: valid data, switch turned off */
				o->action(o->ctx, !kind ? ZR_ACT_RESET :
					  ui->data == ZR_DATA_VALID && !ui->keep_data ? ZR_ACT_REINSTALL_FRESH : ZR_ACT_REINSTALL);
				go(ui, ZR_S_WORK);
				ui->reinstall = kind;
				ui->cancelling = 0;
				ui->from_pc = 0;	/* started here */
			}
		} else if (id == ID_KEEP) {
			if (ui->reinstall && ui->data == ZR_DATA_VALID) {
				ui->keep_data = !ui->keep_data;
				ui->usb_starts = 1;	/* the knob slides */
			}
		} else if (id == ID_BACKSPACE) {
			size_t n = strlen(ui->word);

			while (n && (ui->word[n - 1] & 0xc0) == 0x80)
				n--;
			if (n)
				ui->word[n - 1] = 0;
		} else if (id >= ID_KEY) {
			char s[8];

			if (key_letter(ui->lang, id - ID_KEY, s) &&
			    strlen(ui->word) + strlen(s) <= strlen(ui->reinstall ? T("installer") : T("effacer")))
				strcat(ui->word, s);
		}
		break;
	case ZR_S_LOGS:
		if (id == ID_BACK)
			go(ui, ZR_S_HOME);
		else if (id >= ID_TAB && id < ID_TAB + ZR_LOG_TABS) {
			ui->tab = id - ID_TAB;
			ui->scroll = 0;
		}
		break;
	case ZR_S_DEVICE:
		go(ui, ZR_S_HOME);
		break;
	case ZR_S_WORK:
		if (id == ID_W_RESTART)
			o->action(o->ctx, ZR_ACT_RESTART);
		else if (id == ID_W_LOGS)
			go(ui, ZR_S_LOGS);
		else if (id == ID_W_BACK)
			go(ui, ZR_S_HOME);
		else if (id == ID_W_RING) {
			go(ui, ZR_S_WORKLOG);
			ui->follow = 1;		/* opens on the last lines */
		} else if (id == ID_W_CANCEL) {
			char line[16];

			/* only while nothing has come from the PC; zflash itself refuses once it has written */
			if (can_cancel(ui, o->job(o->ctx, line, sizeof(line)), line)) {
				o->action(o->ctx, ZR_ACT_CANCEL);
				ui->cancelling = 1;
			}
		}
		break;
	case ZR_S_WORKLOG:
		if (id == ID_W_RING)
			go(ui, ZR_S_WORK);	/* the mark and the step, the work went on meanwhile */
		break;
	}
}

void zr_ui_init(struct zr_ui *ui, const struct zr_ops *ops)
{
	memset(ui, 0, sizeof(*ui));
	ui->ops = ops;
	ui->lang = ZR_EN;
	ui->screen = ZR_S_LANG;
	ui->pressed = -1;
	ui->screen_dir = 1;
	ui->screen_starts = 1;		/* the first screen comes in like the others */
	ui->usb_since = -1000000;	/* the switches are at rest */
	ui->console_since = -1000000;
	ui->console_shown = -2;		/* nothing drawn yet */
	ui->idle_starts = 1;
}

int zr_ui_rest(struct zr_ui *ui, long now)
{
	char line[8];

	if (ui->idle_starts || ui->ops->job(ui->ops->ctx, line, sizeof(line)) == ZR_JOB_RUNNING) {
		ui->idle_starts = 0;	/* someone is here, or the work must stay in sight */
		ui->idle_since = now;
	}
	if (ui->asleep || now - ui->idle_since < ZR_REST_MS)
		return 0;
	ui->asleep = 1;
	ui->pressed = -1;
	return 1;
}

int zr_ui_watch(struct zr_ui *ui)
{
	char line[16];
	int mode;

	if (!ui->ops->job_from_pc || ui->screen == ZR_S_WORK || ui->screen == ZR_S_WORKLOG)
		return 0;
	mode = ui->ops->job_from_pc(ui->ops->ctx);
	if (!mode || ui->ops->job(ui->ops->ctx, line, sizeof(line)) != ZR_JOB_RUNNING)
		return 0;
	/* an installation started from the PC: followed here, nothing else offered */
	ui->from_pc = mode;
	ui->reinstall = 1;
	ui->cancelling = 0;
	ui->asleep = 0;
	ui->idle_starts = 1;
	go(ui, ZR_S_WORK);
	return 1;
}

int zr_ui_busy(const struct zr_ui *ui, long now)
{
	char line[8];
	int failed;

	if (ui->screen == ZR_S_WORK && ui->ops->job(ui->ops->ctx, line, sizeof(line)) == ZR_JOB_RUNNING)
		return 1;	/* follow the action */
	if (ui->screen == ZR_S_HOME && ui->ops->console && ui->ops->console(ui->ops->ctx, &failed) == ZR_CONSOLE_BUSY)
		return 1;	/* the console is being changed: its row shows the state as soon as it is read */
	return ui->screen_starts || now - ui->screen_since < T_SCREEN ||
	       ui->usb_starts || now - ui->usb_since < T_SWITCH ||
	       ui->console_starts || now - ui->console_since < T_SWITCH;
}

void zr_ui_draw(struct zr_ui *ui, struct zr_canvas *c, long now)
{
	float e = 1.0f;

	ui->now = now;
	if (ui->screen == ZR_S_WORK || ui->screen == ZR_S_WORKLOG) {
		char line[16];

		/* called off while waiting for the PC: the lock is back, home again */
		if (ui->ops->job(ui->ops->ctx, line, sizeof(line)) == ZR_JOB_CANCELLED) {
			ui->cancelling = 0;
			go(ui, ZR_S_HOME);
		}
	}
	if (ui->screen_starts) {
		ui->screen_starts = 0;
		ui->screen_since = now;
	}
	zr_fill(c, 0, 0, ZR_W, zr_height(c) + 1, BLACK);
	if (ui->asleep)
		return;		/* dark until a key or a finger */
	if (now - ui->screen_since < T_SCREEN) {	/* the screen slides in and lights up, fast then slow */
		const float t = 1.0f - (float)(now - ui->screen_since) / T_SCREEN;

		e = 1.0f - t * t * t;
	}
	c->ox = (int)(ui->screen_dir * (1.0f - e) * 40.0f * c->s);
	c->fade = (int)(255.0f * e);
	ui->hots = 0;
	switch (ui->screen) {
	case ZR_S_LANG: draw_lang(ui, c); break;
	case ZR_S_NOTICE: draw_notice(ui, c); break;
	case ZR_S_HOME: draw_home(ui, c); break;
	case ZR_S_CONFIRM: draw_confirm(ui, c); break;
	case ZR_S_LOGS: draw_logs(ui, c); break;
	case ZR_S_DEVICE: draw_device(ui, c); break;
	case ZR_S_WORK: draw_work(ui, c); break;
	case ZR_S_WORKLOG: draw_worklog(ui, c); break;
	}
	if (ui->screen != ZR_S_WORK && ui->screen != ZR_S_WORKLOG)
		battery_mark(ui, c);
	if (ui->focus >= ui->hots)
		ui->focus = ui->hots ? ui->hots - 1 : 0;
	if (ui->pressed >= ui->hots)
		ui->pressed = -1;
	if (ui->pressed >= 0 && !ui->moved && !((ui->screen == ZR_S_LOGS || ui->screen == ZR_S_WORKLOG) && ui->hot[ui->pressed].id == ID_LOGBOX)) {
		const struct zr_hot *h = &ui->hot[ui->pressed];

		zr_shade(c, h->x, h->y, h->w, h->h, 80);	/* under the finger */
	}
	if (ui->focus_shown && ui->hots && !ui->scrolling) {
		const struct zr_hot *h = &ui->hot[ui->focus];

		zr_frame(c, h->x - 4, h->y - 4, h->w + 8, h->h + 8, 2, WHITE);
	}
	c->ox = 0;
	c->fade = 255;
}

static int hot_at(const struct zr_ui *ui, float x, float y)
{
	for (int i = 0; i < ui->hots; i++) {
		const struct zr_hot *h = &ui->hot[i];

		if (x >= h->x && x < h->x + h->w && y >= h->y && y < h->y + h->h)
			return i;
	}
	return -1;
}

int zr_ui_event(struct zr_ui *ui, enum zr_event ev, float x, float y)
{
	const int on_log = ui->screen == ZR_S_LOGS || ui->screen == ZR_S_WORKLOG;

	ui->idle_starts = 1;
	if (ui->asleep) {		/* the first key or touch only lights the screen again */
		if (ev == ZR_EV_DRAG || ev == ZR_EV_RELEASE)
			return 0;
		ui->asleep = 0;
		ui->swallow = ev == ZR_EV_PRESS;
		return 1;
	}
	if (ui->swallow) {
		if (ev == ZR_EV_DRAG)
			return 0;
		ui->swallow = 0;
		if (ev == ZR_EV_RELEASE)
			return 0;
	}
	if (!ui->hots)
		return 0;
	switch (ev) {
	case ZR_EV_UP:
	case ZR_EV_DOWN:
		if (ui->scrolling) {
			ui->scroll += ev == ZR_EV_DOWN ? LOG_STEP : -LOG_STEP;
			if (ui->scroll < 0)
				ui->scroll = 0;
			if (ui->scroll > ui->scroll_max)
				ui->scroll = ui->scroll_max;
			ui->follow = ui->scroll >= ui->scroll_max;	/* back at the end: it follows again */
		} else if (ev == ZR_EV_UP) {
			ui->focus = (ui->focus + ui->hots - 1) % ui->hots;
		} else if (ui->focus_shown) {
			ui->focus = (ui->focus + 1) % ui->hots;
		}
		ui->focus_shown = 1;
		return 1;
	case ZR_EV_SELECT:
		if (!ui->focus_shown)
			ui->focus_shown = 1;	/* the first press only shows where we are */
		else if (on_log && ui->hot[ui->focus].id == ID_LOGBOX)
			ui->scrolling = !ui->scrolling;
		else
			activate(ui, ui->hot[ui->focus].id);
		return 1;
	case ZR_EV_PRESS:
		ui->focus_shown = 0;
		ui->scrolling = 0;
		ui->pressed = hot_at(ui, x, y);
		ui->moved = 0;
		ui->press_x = x;
		ui->press_y = ui->last_y = y;
		return 1;
	case ZR_EV_DRAG:
		if (ui->pressed < 0)
			return 0;
		if (x - ui->press_x > 10 || ui->press_x - x > 10 || y - ui->press_y > 10 || ui->press_y - y > 10)
			ui->moved = 1;
		if (on_log && ui->hot[ui->pressed].id == ID_LOGBOX) {	/* the log follows the finger */
			ui->scroll -= y - ui->last_y;
			if (ui->scroll < 0)
				ui->scroll = 0;
			if (ui->scroll > ui->scroll_max)
				ui->scroll = ui->scroll_max;
			ui->follow = ui->scroll >= ui->scroll_max;
		}
		ui->last_y = y;
		return 1;
	case ZR_EV_RELEASE:
		if (ui->pressed >= 0 && !ui->moved && hot_at(ui, x, y) == ui->pressed) {
			const int id = ui->hot[ui->pressed].id;

			ui->focus = ui->pressed;
			ui->pressed = -1;
			activate(ui, id);
		}
		ui->pressed = -1;
		return 1;
	}
	return 0;
}
