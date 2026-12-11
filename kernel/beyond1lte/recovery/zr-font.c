// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * zrecovery: text. The fonts come as outlines in the .zpol blob made by
 * mkpolice.py; each character is filled here at the size asked for, once,
 * then kept.
 */
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "zr.h"

struct face {
	int id, upm, ascent, descent, glyphs;
	const uint8_t *table;		/* glyphs * 10 bytes: code u32, advance u16, offset u32 */
	const uint8_t *outlines;
	size_t outlines_size;
};

#define MAX_FACES 8
static struct face faces[MAX_FACES];
static int face_count;

static unsigned rd16(const uint8_t *p)
{
	return p[0] | p[1] << 8;
}

static int rds16(const uint8_t *p)
{
	return (int16_t)rd16(p);
}

static uint32_t rd32(const uint8_t *p)
{
	return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24;
}

int zr_font_init(const uint8_t *blob, size_t size)
{
	size_t off = 8;
	int n;

	if (size < 8 || memcmp(blob, "ZPOL1", 6))
		return -1;
	n = rd16(blob + 6);
	if (n > MAX_FACES)
		return -1;
	for (int i = 0; i < n; i++) {
		struct face *f = &faces[i];

		if (off + 14 > size)
			return -1;
		f->id = rd16(blob + off);
		f->upm = rd16(blob + off + 2);
		f->ascent = rds16(blob + off + 4);
		f->descent = rds16(blob + off + 6);
		f->glyphs = rd16(blob + off + 8);
		f->outlines_size = rd32(blob + off + 10);
		off += 14;
		f->table = blob + off;
		off += (size_t)f->glyphs * 10;
		f->outlines = blob + off;
		off += f->outlines_size;
		if (off > size || !f->upm)
			return -1;
	}
	face_count = n;
	return 0;
}

static const struct face *face_of(int id)
{
	for (int i = 0; i < face_count; i++)
		if (faces[i].id == id)
			return &faces[i];
	return face_count ? &faces[0] : NULL;
}

/* The glyph's table entry, or that of '?' for a character the font lacks. */
static const uint8_t *glyph_entry(const struct face *f, uint32_t code)
{
	for (int pass = 0; pass < 2; pass++) {
		int lo = 0, hi = f->glyphs - 1;

		while (lo <= hi) {
			int mid = (lo + hi) / 2;
			uint32_t c = rd32(f->table + mid * 10);

			if (c == code)
				return f->table + mid * 10;
			if (c < code)
				lo = mid + 1;
			else
				hi = mid - 1;
		}
		code = '?';
	}
	return NULL;
}

static uint32_t utf8_next(const char **s, const char *end)
{
	const unsigned char *p = (const unsigned char *)*s;
	uint32_t c = *p++;
	int more = c >= 0xf0 ? 3 : c >= 0xe0 ? 2 : c >= 0xc0 ? 1 : 0;

	if (more)
		c &= 0x3f >> more;
	while (more-- && (const char *)p < end && (*p & 0xc0) == 0x80)
		c = c << 6 | (*p++ & 0x3f);
	*s = (const char *)p;
	return c;
}

float zr_ascent(int face, float size)
{
	const struct face *f = face_of(face);

	return f ? size * f->ascent / f->upm : size;
}

float zr_line(int face)
{
	const struct face *f = face_of(face);

	return f ? (float)(f->ascent - f->descent) / f->upm : 1.0f;
}

float zr_text_width(int face, float size, float spacing, const char *s, size_t n)
{
	const struct face *f = face_of(face);
	const char *end = s + n;
	float w = 0.0f;

	if (!f)
		return 0.0f;
	while (s < end) {
		const uint8_t *e = glyph_entry(f, utf8_next(&s, end));

		if (e)
			w += size * rd16(e + 4) / f->upm + spacing;
	}
	return w;
}

/* Filled glyphs, kept by face, pixel size and character. */
struct glyph {
	int face, code;
	float px;
	int w, h, left, top;	/* bitmap box, relative to the pen on the baseline */
	uint8_t *alpha;
};

#define CACHE 2048
static struct glyph cache[CACHE];

struct pt {
	float x, y;
};

static void curve(struct zr_raster *r, struct pt a, struct pt b, struct pt c, int steps)
{
	struct pt prev = a;

	for (int i = 1; i <= steps; i++) {
		float t = (float)i / steps, u = 1.0f - t;
		struct pt p = { u * u * a.x + 2 * u * t * b.x + t * t * c.x, u * u * a.y + 2 * u * t * b.y + t * t * c.y };

		zr_raster_line(r, prev.x, prev.y, p.x, p.y);
		prev = p;
	}
}

static const struct glyph *glyph_get(const struct face *f, uint32_t code, float px)
{
	unsigned slot = (code * 31u + (unsigned)(px * 16.0f) * 131u + (unsigned)f->id) % CACHE;
	const float k = px / f->upm;
	const uint8_t *e, *o, *p;
	struct zr_raster r;
	struct glyph *g;
	int contours, xmin = 32767, ymin = 32767, xmax = -32768, ymax = -32768;

	for (int probe = 0; probe < CACHE; probe++, slot = (slot + 1) % CACHE) {
		g = &cache[slot];
		if (!g->face)
			break;
		if (g->face == f->id && g->code == (int)code && g->px == px)
			return g;
	}
	if (g->face)
		return NULL;		/* cache full: more than the screens can need */
	e = glyph_entry(f, code);
	if (!e)
		return NULL;
	o = f->outlines + rd32(e + 6);
	contours = rd16(o);
	p = o + 2;
	for (int i = 0; i < contours; i++) {
		int n = rd16(p);

		p += 2;
		for (int j = 0; j < n; j++, p += 5) {
			int x = rds16(p), y = rds16(p + 2);

			if (x < xmin) xmin = x;
			if (x > xmax) xmax = x;
			if (y < ymin) ymin = y;
			if (y > ymax) ymax = y;
		}
	}
	g->face = f->id;
	g->code = code;
	g->px = px;
	if (!contours || xmax < xmin)
		return g;		/* a space: nothing to draw */
	g->left = (int)floorf(xmin * k) - 1;
	g->top = (int)floorf(-ymax * k) - 1;
	g->w = (int)ceilf(xmax * k) - g->left + 2;
	g->h = (int)ceilf(-ymin * k) - g->top + 2;
	g->alpha = malloc((size_t)g->w * g->h);
	if (!g->alpha || zr_raster_init(&r, g->w, g->h)) {
		g->w = g->h = 0;
		return g;
	}
	p = o + 2;
	for (int i = 0; i < contours; i++) {
		int n = rd16(p), steps = 2 + (int)(px / 16.0f);
		const uint8_t *pts = p + 2;
		struct pt first, prev, ctrl = { 0, 0 };
		int have_ctrl = 0, start = 0;

		if (steps > 12)
			steps = 12;
		p = pts + n * 5;
#define PT(j) ((struct pt){ rds16(pts + (j) * 5) * k - g->left, -rds16(pts + (j) * 5 + 2) * k - g->top })
#define ON(j) (pts[(j) * 5 + 4])
		if (n < 2)
			continue;
		/* start on a point of the curve, or between two control points */
		if (ON(0)) {
			first = PT(0);
			start = 1;
		} else if (ON(n - 1)) {
			first = PT(n - 1);
		} else {
			struct pt a = PT(0), b = PT(n - 1);

			first = (struct pt){ (a.x + b.x) / 2, (a.y + b.y) / 2 };
		}
		prev = first;
		for (int j = 0; j < n; j++) {
			int idx = (start + j) % n;
			struct pt q = PT(idx);

			if (ON(idx)) {
				if (have_ctrl)
					curve(&r, prev, ctrl, q, steps);
				else
					zr_raster_line(&r, prev.x, prev.y, q.x, q.y);
				have_ctrl = 0;
				prev = q;
			} else {
				if (have_ctrl) {
					struct pt mid = { (ctrl.x + q.x) / 2, (ctrl.y + q.y) / 2 };

					curve(&r, prev, ctrl, mid, steps);
					prev = mid;
				}
				ctrl = q;
				have_ctrl = 1;
			}
		}
		if (have_ctrl)
			curve(&r, prev, ctrl, first, steps);
		else
			zr_raster_line(&r, prev.x, prev.y, first.x, first.y);
#undef PT
#undef ON
	}
	zr_raster_finish(&r, g->alpha);
	zr_raster_free(&r);
	return g;
}

void zr_text(struct zr_canvas *c, float x, float baseline, int face, float size, float spacing,
	     uint32_t rgb, const char *s, size_t n)
{
	const struct face *f = face_of(face);
	const char *end = s + n;
	const float px = size * c->s;
	float pen = x * c->s;
	const int by = (int)lroundf(baseline * c->s);

	if (!f)
		return;
	while (s < end) {
		uint32_t code = utf8_next(&s, end);
		const uint8_t *e = glyph_entry(f, code);
		const struct glyph *g = glyph_get(f, code, px);

		if (g && g->alpha && g->w)
			zr_blend_alpha(c, (int)lroundf(pen) + g->left, by + g->top, g->w, g->h, g->alpha, rgb);
		if (e)
			pen += px * rd16(e + 4) / f->upm + spacing * c->s;
	}
}
