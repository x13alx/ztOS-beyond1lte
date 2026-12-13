// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * zrecovery: canvas, filled shapes and line icons. No library: the phone's
 * recovery image carries nothing but this program.
 */
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "zr.h"

int zr_canvas_init(struct zr_canvas *c, int w, int h)
{
	c->w = w;
	c->h = h;
	c->s = w / ZR_W;
	c->ox = 0;
	c->fade = 255;
	c->px = calloc((size_t)w * h, sizeof(*c->px));
	zr_unclip(c);
	return c->px ? 0 : -1;
}

void zr_canvas_free(struct zr_canvas *c)
{
	free(c->px);
	c->px = NULL;
}

float zr_height(const struct zr_canvas *c)
{
	return c->h / c->s;
}

static int px_of(const struct zr_canvas *c, float u)
{
	return (int)lroundf(u * c->s);
}

void zr_clip(struct zr_canvas *c, float x, float y, float w, float h)
{
	c->cx0 = px_of(c, x) + c->ox;
	c->cy0 = px_of(c, y);
	c->cx1 = px_of(c, x + w) + c->ox;
	c->cy1 = px_of(c, y + h);
	if (c->cx0 < 0)
		c->cx0 = 0;
	if (c->cy0 < 0)
		c->cy0 = 0;
	if (c->cx1 > c->w)
		c->cx1 = c->w;
	if (c->cy1 > c->h)
		c->cy1 = c->h;
}

void zr_unclip(struct zr_canvas *c)
{
	c->cx0 = c->cy0 = 0;
	c->cx1 = c->w;
	c->cy1 = c->h;
}

static uint32_t faded(const struct zr_canvas *c, uint32_t rgb)
{
	if (c->fade >= 255)
		return rgb;
	return ((rgb >> 16 & 0xff) * c->fade / 255) << 16 | ((rgb >> 8 & 0xff) * c->fade / 255) << 8 |
	       (rgb & 0xff) * c->fade / 255;
}

static void fill_px(struct zr_canvas *c, int x0, int y0, int x1, int y1, uint32_t rgb)
{
	x0 += c->ox;
	x1 += c->ox;
	rgb = faded(c, rgb);
	if (x0 < c->cx0)
		x0 = c->cx0;
	if (y0 < c->cy0)
		y0 = c->cy0;
	if (x1 > c->cx1)
		x1 = c->cx1;
	if (y1 > c->cy1)
		y1 = c->cy1;
	for (int y = y0; y < y1; y++)
		for (int x = x0; x < x1; x++)
			c->px[(size_t)y * c->w + x] = rgb;
}

/* Edges are snapped to whole pixels: flat tiles stay sharp at every scale. */
void zr_fill(struct zr_canvas *c, float x, float y, float w, float h, uint32_t rgb)
{
	fill_px(c, px_of(c, x), px_of(c, y), px_of(c, x + w), px_of(c, y + h), rgb);
}

void zr_frame(struct zr_canvas *c, float x, float y, float w, float h, float t, uint32_t rgb)
{
	int x0 = px_of(c, x), y0 = px_of(c, y), x1 = px_of(c, x + w), y1 = px_of(c, y + h);
	int tp = px_of(c, t);

	if (tp < 1)
		tp = 1;
	fill_px(c, x0, y0, x1, y0 + tp, rgb);
	fill_px(c, x0, y1 - tp, x1, y1, rgb);
	fill_px(c, x0, y0, x0 + tp, y1, rgb);
	fill_px(c, x1 - tp, y0, x1, y1, rgb);
}

void zr_shade(struct zr_canvas *c, float x, float y, float w, float h, int alpha)
{
	int x0 = px_of(c, x) + c->ox, y0 = px_of(c, y), x1 = px_of(c, x + w) + c->ox, y1 = px_of(c, y + h);

	if (x0 < c->cx0)
		x0 = c->cx0;
	if (y0 < c->cy0)
		y0 = c->cy0;
	if (x1 > c->cx1)
		x1 = c->cx1;
	if (y1 > c->cy1)
		y1 = c->cy1;
	for (int py = y0; py < y1; py++)
		for (int px = x0; px < x1; px++) {
			uint32_t *d = &c->px[(size_t)py * c->w + px];

			*d = ((*d >> 16 & 0xff) * (255 - alpha) / 255) << 16 |
			     ((*d >> 8 & 0xff) * (255 - alpha) / 255) << 8 | (*d & 0xff) * (255 - alpha) / 255;
		}
}

void zr_blend_alpha(struct zr_canvas *c, int px, int py, int w, int h, const uint8_t *a, uint32_t rgb)
{
	int r, g, b;

	px += c->ox;
	rgb = faded(c, rgb);
	r = rgb >> 16 & 0xff;
	g = rgb >> 8 & 0xff;
	b = rgb & 0xff;
	for (int y = 0; y < h; y++) {
		int cy = py + y;

		if (cy < c->cy0 || cy >= c->cy1)
			continue;
		for (int x = 0; x < w; x++) {
			int cx = px + x, v = a[(size_t)y * w + x];
			uint32_t *d;

			if (!v || cx < c->cx0 || cx >= c->cx1)
				continue;
			d = &c->px[(size_t)cy * c->w + cx];
			int dr = *d >> 16 & 0xff, dg = *d >> 8 & 0xff, db = *d & 0xff;

			dr += (r - dr) * v / 255;
			dg += (g - dg) * v / 255;
			db += (b - db) * v / 255;
			*d = (uint32_t)dr << 16 | (uint32_t)dg << 8 | (uint32_t)db;
		}
	}
}

/*
 * Filled shapes. Each edge adds, to every pixel it crosses, the signed area
 * it covers there, and the full height to the pixel on its right; a running
 * sum along each row then gives the coverage (non-zero winding).
 */
int zr_raster_init(struct zr_raster *r, int w, int h)
{
	r->w = w;
	r->h = h;
	r->acc = calloc((size_t)w * h + 4, sizeof(*r->acc));
	return r->acc ? 0 : -1;
}

void zr_raster_free(struct zr_raster *r)
{
	free(r->acc);
	r->acc = NULL;
}

void zr_raster_line(struct zr_raster *r, float x0, float y0, float x1, float y1)
{
	float dir = 1.0f, dxdy, x;
	int ya, yb;

	if (y0 == y1)
		return;
	if (y0 > y1) {
		float t;

		t = x0, x0 = x1, x1 = t;
		t = y0, y0 = y1, y1 = t;
		dir = -1.0f;
	}
	dxdy = (x1 - x0) / (y1 - y0);
	x = x0;
	if (y0 < 0.0f)
		x -= y0 * dxdy;
	ya = y0 < 0.0f ? 0 : (int)y0;
	yb = (int)ceilf(y1);
	if (yb > r->h)
		yb = r->h;
	for (int y = ya; y < yb; y++) {
		float top = y > y0 ? (float)y : y0, bottom = y + 1 < y1 ? (float)(y + 1) : y1;
		float dy = bottom - top, xnext = x + dxdy * dy, d = dy * dir;
		float xa = x < xnext ? x : xnext, xb = x < xnext ? xnext : x;
		float xaf, xbc;
		float *row = r->acc + (size_t)y * r->w;
		int ia, ib;

		if (xa < 0.0f)
			xa = 0.0f;
		if (xb > r->w - 1.0f)
			xb = r->w - 1.0f;
		if (xb < xa)
			xb = xa;
		xaf = floorf(xa);
		xbc = ceilf(xb);
		ia = (int)xaf;
		ib = (int)xbc;
		if (ib <= ia + 1) {
			float mid = 0.5f * (xa + xb) - xaf;

			row[ia] += d - d * mid;
			row[ia + 1] += d * mid;
		} else {
			float s = 1.0f / (xb - xa), fa = xa - xaf, a0 = 0.5f * s * (1.0f - fa) * (1.0f - fa);
			float fb = xb - xbc + 1.0f, am = 0.5f * s * fb * fb;

			row[ia] += d * a0;
			if (ib == ia + 2) {
				row[ia + 1] += d * (1.0f - a0 - am);
			} else {
				float a1 = s * (1.5f - fa);

				row[ia + 1] += d * (a1 - a0);
				for (int i = ia + 2; i < ib - 1; i++)
					row[i] += d * s;
				row[ib - 1] += d * (1.0f - (a1 + (ib - ia - 3) * s) - am);
			}
			row[ib] += d * am;
		}
		x = xnext;
	}
}

void zr_raster_finish(struct zr_raster *r, uint8_t *alpha)
{
	for (int y = 0; y < r->h; y++) {
		float sum = 0.0f;

		for (int x = 0; x < r->w; x++) {
			float v;

			sum += r->acc[(size_t)y * r->w + x];
			v = fabsf(sum);
			alpha[(size_t)y * r->w + x] = v >= 1.0f ? 255 : (uint8_t)(v * 255.0f + 0.5f);
		}
	}
}

/*
 * Line icons: a few segments and arcs in a 24 x 24 box, drawn with round
 * ends. One coverage value per pixel, from its distance to the nearest
 * segment, so strokes that meet do not darken each other.
 */
struct seg {
	float x0, y0, x1, y1;
};

#define MAX_SEGS 96
struct shape {
	struct seg s[MAX_SEGS];
	int n;
};

static void seg_add(struct shape *sh, float x0, float y0, float x1, float y1)
{
	if (sh->n < MAX_SEGS)
		sh->s[sh->n++] = (struct seg){ x0, y0, x1, y1 };
}

static void poly(struct shape *sh, const float *p, int points, int closed)
{
	for (int i = 0; i + 1 < points; i++)
		seg_add(sh, p[2 * i], p[2 * i + 1], p[2 * i + 2], p[2 * i + 3]);
	if (closed)
		seg_add(sh, p[2 * points - 2], p[2 * points - 1], p[0], p[1]);
}

/* Angles in degrees, y pointing down, from a0 to a1 through decreasing angles. */
static void arc(struct shape *sh, float cx, float cy, float r, float a0, float a1)
{
	const int steps = 40;
	float px = 0.0f, py = 0.0f;

	for (int i = 0; i <= steps; i++) {
		float a = (a0 + (a1 - a0) * i / steps) * (float)M_PI / 180.0f;
		float x = cx + r * cosf(a), y = cy + r * sinf(a);

		if (i)
			seg_add(sh, px, py, x, y);
		px = x;
		py = y;
	}
}

#define POLY(sh, closed, ...) do { \
	static const float p_[] = { __VA_ARGS__ }; \
	poly(sh, p_, (int)(sizeof(p_) / sizeof(p_[0]) / 2), closed); \
} while (0)

static void icon_shape(struct shape *sh, enum zr_icon icon)
{
	sh->n = 0;
	switch (icon) {
	case ZR_ICON_RESTART:	/* an open circle and its arrow head */
		arc(sh, 12, 12, 8, 180, -128.9f);
		POLY(sh, 0, 4, 4, 4, 9, 9, 9);
		break;
	case ZR_ICON_POWER:
		POLY(sh, 0, 12, 3, 12, 12);
		arc(sh, 12, 12, 8, 225, -45);
		break;
	case ZR_ICON_DOWNLOAD:
		POLY(sh, 0, 12, 4, 12, 15);
		POLY(sh, 0, 7, 11, 12, 16, 17, 11);
		POLY(sh, 0, 5, 20, 19, 20);
		break;
	case ZR_ICON_LOGS:
		POLY(sh, 1, 6, 4, 18, 4, 18, 20, 6, 20);
		POLY(sh, 0, 9, 8, 15, 8);
		POLY(sh, 0, 9, 12, 15, 12);
		POLY(sh, 0, 9, 16, 13, 16);
		break;
	case ZR_ICON_INSTALL:
		POLY(sh, 1, 4, 7, 20, 7, 20, 17, 4, 17);
		POLY(sh, 0, 12, 10, 12, 14);
		POLY(sh, 0, 10, 12, 14, 12);
		break;
	case ZR_ICON_TRASH:
		POLY(sh, 0, 5, 7, 19, 7);
		POLY(sh, 0, 9, 7, 9, 4, 15, 4, 15, 7);
		POLY(sh, 0, 7, 7, 8, 20, 16, 20, 17, 7);
		break;
	case ZR_ICON_UP:
		POLY(sh, 0, 6, 15, 12, 9, 18, 15);
		break;
	case ZR_ICON_NEXT:
		POLY(sh, 0, 9, 6, 15, 12, 9, 18);
		break;
	case ZR_ICON_BACKSPACE:
		POLY(sh, 1, 9, 6, 20, 6, 20, 18, 9, 18, 3, 12);
		POLY(sh, 0, 12, 9.5f, 17, 14.5f);
		POLY(sh, 0, 17, 9.5f, 12, 14.5f);
		break;
	case ZR_ICON_SHELL_RING:	/* the journal of the work: a prompt, ">_", in a ring */
		arc(sh, 12, 12, 11, 360, 0);
		POLY(sh, 0, 7.5f, 8.5f, 11, 12, 7.5f, 15.5f);
		POLY(sh, 0, 12.5f, 15.5f, 16.5f, 15.5f);
		break;
	case ZR_ICON_BACK_RING:		/* back to the follow-up screen: an arrow to the left, in the same ring */
		arc(sh, 12, 12, 11, 360, 0);
		POLY(sh, 0, 17, 12, 7, 12);
		POLY(sh, 0, 11, 8, 7, 12, 11, 16);
		break;
	}
}

static float seg_dist(const struct seg *s, float px, float py)
{
	float vx = s->x1 - s->x0, vy = s->y1 - s->y0, wx = px - s->x0, wy = py - s->y0;
	float len2 = vx * vx + vy * vy, t = len2 > 0.0f ? (wx * vx + wy * vy) / len2 : 0.0f;

	if (t < 0.0f)
		t = 0.0f;
	if (t > 1.0f)
		t = 1.0f;
	wx -= t * vx;
	wy -= t * vy;
	return sqrtf(wx * wx + wy * wy);
}

void zr_icon(struct zr_canvas *c, enum zr_icon icon, float x, float y, float size, float stroke, uint32_t rgb)
{
	struct shape sh;
	const float k = size * c->s / 24.0f;		/* pixels per icon unit */
	const float half = 0.5f * stroke * k;
	const int x0 = px_of(c, x), y0 = px_of(c, y), n = (int)ceilf(size * c->s) + 1;
	uint8_t *alpha = calloc((size_t)n * n, 1);

	if (!alpha)
		return;
	icon_shape(&sh, icon);
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			float best = 1e9f, px = (i + 0.5f) / k, py = (j + 0.5f) / k, cov;

			for (int m = 0; m < sh.n; m++) {
				float d = seg_dist(&sh.s[m], px, py);

				if (d < best)
					best = d;
			}
			cov = half + 0.5f - best * k;
			if (cov > 0.0f)
				alpha[(size_t)j * n + i] = cov >= 1.0f ? 255 : (uint8_t)(cov * 255.0f);
		}
	}
	zr_blend_alpha(c, x0, y0, n, n, alpha, rgb);
	free(alpha);
}

/*
 * The ztOS mark: the two shards of ztMETRO's logo (ztos-core,
 * ztmetro/assets/logo/ztmetro-logo.svg, view box 73.65 x 68.49), filled by
 * our own rasteriser at the size asked.
 */
#define LOGO_W	73.65f
#define LOGO_H	68.49f

float zr_logo_height(float w)
{
	return w * LOGO_H / LOGO_W;
}

void zr_logo(struct zr_canvas *c, float x, float y, float w, uint32_t rgb)
{
	static const float shards[2][6] = {
		{ 46.47f, 10.87f, 0.0f, 18.23f, 0.0f, 65.35f },
		{ 73.65f, 68.49f, 23.23f, 61.63f, 73.64f, 0.0f },
	};
	const float k = w * c->s / LOGO_W;
	const int pw = (int)ceilf(LOGO_W * k) + 1, ph = (int)ceilf(LOGO_H * k) + 1;
	struct zr_raster r;
	uint8_t *alpha;

	if (pw <= 1 || ph <= 1 || zr_raster_init(&r, pw, ph))
		return;
	alpha = calloc((size_t)pw * ph, 1);
	if (alpha) {
		for (int s = 0; s < 2; s++)
			for (int i = 0; i < 3; i++) {
				const int j = (i + 1) % 3;

				zr_raster_line(&r, shards[s][2 * i] * k, shards[s][2 * i + 1] * k,
					       shards[s][2 * j] * k, shards[s][2 * j + 1] * k);
			}
		zr_raster_finish(&r, alpha);
		zr_blend_alpha(c, px_of(c, x), px_of(c, y), pw, ph, alpha, rgb);
		free(alpha);
	}
	zr_raster_free(&r);
}
