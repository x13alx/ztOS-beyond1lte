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
#define TOP	44.0f
#define INNER	(ZR_W - 2 * PAD)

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

enum { ID_RESTART, ID_POWEROFF, ID_DOWNLOAD, ID_LOGS, ID_REINSTALL, ID_RESET, ID_USB, ID_DEVICE };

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
		{ ZR_ICON_INSTALL, GREY_T, T("réinstaller ztOS"), T("carte SD ou USB") },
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
	/* USB shell switch: always off when the recovery starts */
	{
		const char *state = ui->usb_shell ? T("allumé") : T("éteint par défaut");
		const float sx = PAD + INNER - 12 - 52;
		float sy, p = 1.0f;

		if (ui->usb_starts) {
			ui->usb_starts = 0;
			ui->usb_since = ui->now;
		}
		if (ui->now - ui->usb_since < T_SWITCH)
			p = (float)(ui->now - ui->usb_since) / T_SWITCH;
		if (!ui->usb_shell)
			p = 1.0f - p;		/* 0: knob on the left, 1: on the right */
		h = 28 + row_texts_h(INNER - 24 - 64, T("shell par USB"), state);
		sy = y + (h - 26) / 2;
		zr_fill(c, PAD, y, INNER, h, GREY_P);
		row_texts(c, PAD + 12, y + 14, INNER - 24 - 64, T("shell par USB"), state, GREY_L);
		if (p > 0.5f)
			zr_fill(c, sx, sy, 52, 26, ACCENT);
		zr_frame(c, sx, sy, 52, 26, 2, WHITE);
		zr_fill(c, sx + 4 + p * (52 - 8 - 12), sy + 4, 12, 18, WHITE);
	}
	hot(ui, PAD, y, INNER, h, ID_USB);
	y += h + 14;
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

enum { ID_CANCEL = 1, ID_DO, ID_BACKSPACE, ID_KEY = 200 };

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

	y = header(ui, c, ui->reinstall ? T("réinstaller ztOS") : T("remise à zéro"), 40, 1.1f) + 18;
	y += text(c, PAD, y, INNER, &S_BODY, ui->reinstall
		  ? T("ztOS sera réinstallé depuis le PC, par le câble USB. Tout ce qui est sur le téléphone sera remplacé : système, comptes, réglages, fichiers.")
		  : T("Toutes les données de ztOS seront effacées : comptes, réglages, fichiers. Le système et la recovery restent en place.")) + 18;
	zr_fill(c, PAD, y, INNER, 28 + 3 * line_h(&box) + 12, GREY_P);
	y += 14;
	y += text(c, PAD + 12, y, INNER - 24, &box, T("partition : USERDATA, trouvée par son nom")) + 6;
	y += text(c, PAD + 12, y, INNER - 24, &box, T("taille : vérifiée avant toute écriture")) + 6;
	y += text(c, PAD + 12, y, INNER - 24, &box, T("EFS : non touché")) + 14 + 18;
	snprintf(line, sizeof(line), "%s %s", T("pour confirmer, saisir le mot :"), word);
	y += text(c, PAD, y, INNER, &label, line) + 8;
	zr_fill(c, PAD, y, INNER, 48, WHITE);
	text(c, PAD + 12, y + (48 - line_h(&typed)) / 2, INNER - 24, &typed, ui->word);
	y += 48 + 18;
	two_buttons(ui, c, y, 48, T("annuler"), BLACK, ID_CANCEL, word, complete ? RED : RED_DIM,
		    complete ? WHITE : 0xc9a3a3, ID_DO);
	y += 48 + 18;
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
	note_h = text(NULL, 0, 0, INNER, &S_NOTE, T("Le bouton s'allume quand le mot est complet. Aucune action sans cette saisie."));
	text(c, PAD, zr_height(c) - PAD - note_h, INNER, &S_NOTE,
	     T("Le bouton s'allume quand le mot est complet. Aucune action sans cette saisie."));
}

/* ---- 7. a long action at work ---- */

static void draw_work(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct style state = { ZR_LIGHT, 22, 0, 0, WHITE }, warn = { ZR_BOLD, 14, 0, 0, WHITE };
	const struct style mono = { ZR_MONO, 12, 1.45f, 0, 0xd6d6d6 };
	char line[160];
	const enum zr_job job = ui->ops->job(ui->ops->ctx, line, sizeof(line));
	float y = header(ui, c, ui->reinstall ? T("réinstaller ztOS") : T("remise à zéro"), 40, 1.1f) + 18;

	y += text(c, PAD, y, INNER, &state,
		  job == ZR_JOB_FAILED ? T("échec : voir les journaux") : job != ZR_JOB_RUNNING ? T("terminé") :
		  ui->reinstall ? T("en attente du PC") : T("remise à zéro en cours")) + 14;
	if (job == ZR_JOB_RUNNING) {
		if (ui->reinstall)
			y += text(c, PAD, y, INNER, &S_BODY, T("Branchez le téléphone au PC et lancez l'installation de ztOS depuis le PC. L'écriture commence quand le PC se connecte.")) + 18;
		zr_fill(c, PAD, y, INNER, 28 + line_h(&warn), RED_DIM);
		text(c, PAD + 12, y + 14, INNER - 24, &warn, T("Ne pas éteindre le téléphone."));
		y += 28 + line_h(&warn) + 18;
	}
	if (line[0]) {		/* the last thing the action said */
		const float h = text_box(NULL, 0, 0, INNER - 24, &mono, line, LEFT, 1);

		zr_fill(c, PAD, y, INNER, h + 24, 0x0e0e0e);
		text_box(c, PAD + 12, y + 12, INNER - 24, &mono, line, LEFT, 1);
	}
	if (job != ZR_JOB_RUNNING)	/* no way out while it writes */
		button(ui, c, PAD, zr_height(c) - PAD - 48, INNER, 48, BLACK, WHITE, T("retour"), ID_CANCEL);
}

/* ---- 5. logs ---- */

enum { ID_COPY = 1, ID_BACK, ID_LOGBOX, ID_TAB = 10 };

#define LOG_STEP	112.0f	/* one press of a volume key: about five lines */

static void draw_logs(struct zr_ui *ui, struct zr_canvas *c)
{
	const struct style big = { ZR_LIGHT, 30, 1.1f, 0, WHITE }, small = { ZR_BOLD, 12, 0, 1, GREY_L };
	const char *const tabs[ZR_LOG_TABS] = { T("noyau"), T("système"), T("plantage") };
	const struct zr_log_line *lines = NULL;
	struct style mono = { ZR_MONO, 12, 1.45f, 0, 0xd6d6d6 };
	char name[48], up[48];
	float y = TOP, x = PAD, bottom = zr_height(c) - PAD - 48, bh, used = 0, total = 0;
	size_t n;

	title_of(ui, name, sizeof(name));
	upper(up, sizeof(up), name);
	text_box(c, PAD, y + zr_ascent(ZR_LIGHT, 30) + (line_h(&big) - 30 * zr_line(ZR_LIGHT)) / 2 - zr_ascent(ZR_BOLD, 12),
		 INNER, &small, up, RIGHT, 0);
	y += text(c, PAD, y, INNER, &big, T("journaux")) + 14;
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
	bh = bottom - 14 - y;
	zr_fill(c, PAD, y, INNER, bh, 0x0e0e0e);
	n = ui->ops->log(ui->ops->ctx, ui->tab, &lines);
	for (size_t i = 0; i < n; i++)
		total += text_box(NULL, 0, 0, INNER - 24 - 6, &mono, lines[i].text, LEFT, 1) + 5;
	ui->scroll_max = total - 5 > bh - 24 ? total - 5 - (bh - 24) : 0;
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
	two_buttons(ui, c, bottom, 48, T("copier par USB"), ACCENT, ID_COPY, T("retour"), BLACK, WHITE, ID_BACK);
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
		{ ZR_I_CPU, T("processeur") }, { ZR_I_GPU, T("puce graphique") }, { ZR_I_MEMORY_GB, T("mémoire") },
		{ ZR_I_STORAGE, T("stockage") }, { ZR_I_PMIC, T("alimentation") },
		{ ZR_I_CHARGER, T("charge, USB-C, vibreur") }, { ZR_I_WIFI, "Wi-Fi" }, { ZR_I_BT, "Bluetooth" },
		{ ZR_I_MODEM, T("modem") },
	};
	const struct style lab = { ZR_REGULAR, 13, 0, 0, GREY_L }, val = { ZR_BOLD, 13, 0, 0, WHITE };
	float y = header(ui, c, T("informations sur l'appareil"), 30, 1.15f) + 14;

	for (size_t i = 0; i < sizeof(rows) / sizeof(rows[0]); i++) {
		const float lw = zr_text_width(lab.face, lab.size, 0, rows[i].label, strlen(rows[i].label));
		char v[96];
		float h;

		if (!info(ui, rows[i].what, v, sizeof(v)))
			snprintf(v, sizeof(v), "%s", T("non lu"));
		else if (rows[i].what == ZR_I_MEMORY_GB)
			snprintf(v + strlen(v), sizeof(v) - strlen(v), " %s", T("Go"));
		text(c, PAD, y + 6, lw + 1, &lab, rows[i].label);
		h = text_box(c, PAD + lw + 12, y + 6, INNER - lw - 12, &val, v, RIGHT, 0);
		y += 6 + h + 6;
		zr_fill(c, PAD, y, INNER, 1, GREY_T);
		y += 1;
	}
	y += 14;
	text(c, PAD, y, INNER, &S_NOTE, T("Valeurs reconnues par la recovery à la lecture du système. Le numéro de série et l'IMEI ne sont jamais copiés dans les journaux."));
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
		case ID_REINSTALL: go(ui, ZR_S_CONFIRM); ui->reinstall = 1; break;
		case ID_RESET: go(ui, ZR_S_CONFIRM); ui->reinstall = 0; break;
		case ID_USB:
			ui->usb_shell = !ui->usb_shell;
			ui->usb_starts = 1;
			o->action(o->ctx, ui->usb_shell ? ZR_ACT_USB_SHELL_ON : ZR_ACT_USB_SHELL_OFF);
			break;
		case ID_DEVICE: go(ui, ZR_S_DEVICE); break;
		}
		break;
	case ZR_S_CONFIRM:
		if (id == ID_CANCEL) {
			go(ui, ZR_S_HOME);
		} else if (id == ID_DO) {
			if (!strcmp(ui->word, ui->reinstall ? T("installer") : T("effacer"))) {
				const int kind = ui->reinstall;

				o->action(o->ctx, kind ? ZR_ACT_REINSTALL : ZR_ACT_RESET);
				go(ui, ZR_S_WORK);
				ui->reinstall = kind;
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
		if (id == ID_COPY)
			o->action(o->ctx, ZR_ACT_COPY_LOGS);
		else if (id == ID_BACK)
			go(ui, ZR_S_HOME);
		else if (id >= ID_TAB && id < ID_TAB + ZR_LOG_TABS) {
			ui->tab = id - ID_TAB;
			ui->scroll = 0;
		}
		break;
	case ZR_S_DEVICE:
	case ZR_S_WORK:
		go(ui, ZR_S_HOME);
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
	ui->usb_since = -1000000;	/* the switch is at rest */
}

int zr_ui_busy(const struct zr_ui *ui, long now)
{
	char line[8];

	if (ui->screen == ZR_S_WORK && ui->ops->job(ui->ops->ctx, line, sizeof(line)) == ZR_JOB_RUNNING)
		return 1;	/* follow the action */
	return ui->screen_starts || now - ui->screen_since < T_SCREEN ||
	       ui->usb_starts || now - ui->usb_since < T_SWITCH;
}

void zr_ui_draw(struct zr_ui *ui, struct zr_canvas *c, long now)
{
	float e = 1.0f;

	ui->now = now;
	if (ui->screen_starts) {
		ui->screen_starts = 0;
		ui->screen_since = now;
	}
	zr_fill(c, 0, 0, ZR_W, zr_height(c) + 1, BLACK);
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
	}
	if (ui->focus >= ui->hots)
		ui->focus = ui->hots ? ui->hots - 1 : 0;
	if (ui->pressed >= ui->hots)
		ui->pressed = -1;
	if (ui->pressed >= 0 && !ui->moved && !(ui->screen == ZR_S_LOGS && ui->hot[ui->pressed].id == ID_LOGBOX)) {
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
	const int on_log = ui->screen == ZR_S_LOGS;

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
