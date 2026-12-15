// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * zrecovery on the phone: the panel and the inputs of the kernel, nothing
 * between. Written for ztOS beyond1lte, 2026-12-11.
 *
 *   zrecovery [--racine DIR] [--systeme DIR] [--etat DIR] [--a-blanc] [--sans-stockage] [--usb-ouvert]
 *
 * --racine   in front of /proc and /sys (tests); "" on the phone
 * --systeme  where the root of ztOS is mounted read-only, if it is
 * --etat     where the recovery keeps its note (the CACHE partition, mounted)
 * --a-blanc  actions are written to <racine>/actions instead of done (tests on the PC)
 * --sans-stockage  image without any storage driver: restart, power off, download
 *            mode and the USB hooks are real; reset and reinstallation fail, visibly
 * --usb-ouvert  the USB shell was opened before the screen (ztOS asked for this
 *            restart to install from the PC, zrecovery-ui.sh): its switch starts
 *            on. Without it, the switch starts off, as the shell does.
 *
 * Screen. First a DRM device (/dev/dri/card*): a dumb buffer of our own,
 * XRGB8888, set on the connected output, and DRM_IOCTL_MODE_DIRTYFB after
 * each picture (simpledrm and bx-decon both take it). If no DRM device can be
 * driven, the framebuffer device /dev/fb0 that DRM_FBDEV_EMULATION gives
 * (32 or 16 bits per pixel). The kernel console is put in graphics mode
 * (KDSETMODE) so that fbcon stops drawing over the picture, and put back at
 * the end. Read-only towards the hardware: no register, no panel command.
 *
 * Inputs. Every /dev/input/event*, looked for again each second because the
 * touchscreen is bound late (ztouch runs in the background): the multitouch
 * position of the first finger (slot 0), scaled from the range the driver
 * reports to the units of the screens; volume up, volume down and power.
 *
 * Tests (scripts/test-zrecovery-b1lte.sh): ZR_ESSAI=DIR replaces the panel by
 * DIR/ecran.ppm (ZR_ESSAI_TAILLE=WxH), reads the events from DIR/evenements
 * (struct input_event, range 0..4095), uses a clock that jumps a second per
 * report so that every movement is finished, writes one line per report to
 * DIR/trace and stops at the end of the file.
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#include <drm/drm.h>
#include <drm/drm_mode.h>
#include <linux/fb.h>
#include <linux/input.h>
#include <linux/kd.h>

#include "zr.h"

extern const uint8_t _binary_zrecovery_zpol_start[], _binary_zrecovery_zpol_end[];

/* ---- the panel ---- */
struct panel {
	int w, h, stride, bpp;		/* bpp: 32 or 16 */
	int roff, goff, boff;		/* bit offsets, 32 bpp */
	uint8_t *map;
	size_t size;
	int drm, fb, tty;		/* file descriptors, -1 if unused */
	uint32_t fb_id, handle, crtc;
	const char *file;		/* tests: the picture goes here */
};

static int drm_open_card(struct panel *p, const char *path)
{
	struct drm_mode_card_res res = { 0 };
	uint32_t conns[8], crtcs[8], encs[8];
	int fd = open(path, O_RDWR | O_CLOEXEC);

	if (fd < 0)
		return -1;
	res.connector_id_ptr = (uintptr_t)conns; res.count_connectors = 8;
	res.crtc_id_ptr = (uintptr_t)crtcs; res.count_crtcs = 8;
	res.encoder_id_ptr = (uintptr_t)encs; res.count_encoders = 8;
	if (ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &res) || !res.count_crtcs)
		goto no;
	for (uint32_t i = 0; i < res.count_connectors && i < 8; i++) {
		struct drm_mode_get_connector c = { .connector_id = conns[i] };
		struct drm_mode_modeinfo modes[32];
		struct drm_mode_create_dumb cd = { 0 };
		struct drm_mode_map_dumb md = { 0 };
		struct drm_mode_fb_cmd fb = { 0 };
		struct drm_mode_crtc crtc = { 0 };
		uint32_t crtc_id = crtcs[0];

		/* first call: the counts; second: the modes only */
		if (ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &c) || !c.count_modes || c.connection != 1)
			continue;
		c.count_props = c.count_encoders = 0;
		if (c.count_modes > 32)
			c.count_modes = 32;
		c.modes_ptr = (uintptr_t)modes;
		if (ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &c) || !c.count_modes)
			continue;
		if (c.encoder_id) {
			struct drm_mode_get_encoder e = { .encoder_id = c.encoder_id };

			if (!ioctl(fd, DRM_IOCTL_MODE_GETENCODER, &e) && e.crtc_id)
				crtc_id = e.crtc_id;
		}
		cd.width = modes[0].hdisplay; cd.height = modes[0].vdisplay; cd.bpp = 32;
		if (ioctl(fd, DRM_IOCTL_MODE_CREATE_DUMB, &cd))
			continue;
		fb.width = cd.width; fb.height = cd.height; fb.pitch = cd.pitch;
		fb.bpp = 32; fb.depth = 24; fb.handle = cd.handle;
		md.handle = cd.handle;
		if (ioctl(fd, DRM_IOCTL_MODE_ADDFB, &fb) || ioctl(fd, DRM_IOCTL_MODE_MAP_DUMB, &md))
			goto no;
		p->map = mmap(NULL, cd.size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, md.offset);
		if (p->map == MAP_FAILED)
			goto no;
		memset(p->map, 0, cd.size);
		crtc.crtc_id = crtc_id; crtc.fb_id = fb.fb_id;
		crtc.set_connectors_ptr = (uintptr_t)&conns[i]; crtc.count_connectors = 1;
		crtc.mode = modes[0]; crtc.mode_valid = 1;
		if (ioctl(fd, DRM_IOCTL_MODE_SETCRTC, &crtc)) {
			munmap(p->map, cd.size);
			goto no;
		}
		p->drm = fd; p->w = cd.width; p->h = cd.height; p->stride = cd.pitch; p->bpp = 32;
		p->roff = 16; p->goff = 8; p->boff = 0;
		p->size = cd.size; p->fb_id = fb.fb_id; p->handle = cd.handle; p->crtc = crtc_id;
		return 0;
	}
no:
	close(fd);
	return -1;
}

static int fb_open(struct panel *p)
{
	struct fb_var_screeninfo v;
	struct fb_fix_screeninfo f;
	int fd = open("/dev/fb0", O_RDWR | O_CLOEXEC);

	if (fd < 0)
		return -1;
	if (ioctl(fd, FBIOGET_VSCREENINFO, &v) || ioctl(fd, FBIOGET_FSCREENINFO, &f) ||
	    (v.bits_per_pixel != 32 && v.bits_per_pixel != 16))
		goto no;
	p->size = (size_t)f.line_length * v.yres;
	p->map = mmap(NULL, p->size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (p->map == MAP_FAILED)
		goto no;
	p->fb = fd; p->w = v.xres; p->h = v.yres; p->stride = f.line_length; p->bpp = v.bits_per_pixel;
	p->roff = v.red.offset; p->goff = v.green.offset; p->boff = v.blue.offset;
	return 0;
no:
	close(fd);
	return -1;
}

static int panel_open(struct panel *p)
{
	const char *essai = getenv("ZR_ESSAI"), *taille = getenv("ZR_ESSAI_TAILLE");
	static char file[256];
	char path[32];

	p->drm = p->fb = p->tty = -1;
	if (essai) {
		p->w = 780; p->h = 1688;
		if (taille && sscanf(taille, "%dx%d", &p->w, &p->h) != 2)
			return -1;
		snprintf(file, sizeof(file), "%s/ecran.ppm", essai);
		p->file = file;
		return 0;
	}
	for (int i = 0; i < 4 && p->drm < 0; i++) {
		snprintf(path, sizeof(path), "/dev/dri/card%d", i);
		drm_open_card(p, path);
	}
	if (p->drm < 0 && fb_open(p)) {
		fprintf(stderr, "zrecovery: no screen (neither /dev/dri/card* nor /dev/fb0)\n");
		return -1;
	}
	p->tty = open("/dev/tty0", O_RDWR | O_CLOEXEC);
	if (p->tty >= 0)
		ioctl(p->tty, KDSETMODE, KD_GRAPHICS);
	return 0;
}

static void panel_show(struct panel *p, const struct zr_canvas *c)
{
	if (p->file) {
		FILE *f = fopen(p->file, "wb");

		if (!f)
			return;
		fprintf(f, "P6\n%d %d\n255\n", c->w, c->h);
		for (int i = 0; i < c->w * c->h; i++) {
			uint8_t rgb[3] = { c->px[i] >> 16, c->px[i] >> 8, c->px[i] };

			fwrite(rgb, 1, 3, f);
		}
		fclose(f);
		return;
	}
	for (int y = 0; y < c->h; y++) {
		const uint32_t *src = c->px + (size_t)y * c->w;
		uint8_t *row = p->map + (size_t)y * p->stride;

		if (p->bpp == 32 && p->roff == 16 && p->goff == 8 && p->boff == 0) {
			memcpy(row, src, (size_t)c->w * 4);
		} else if (p->bpp == 32) {
			uint32_t *dst = (uint32_t *)row;

			for (int x = 0; x < c->w; x++)
				dst[x] = ((src[x] >> 16 & 255) << p->roff) | ((src[x] >> 8 & 255) << p->goff) |
					 ((src[x] & 255) << p->boff);
		} else {
			uint16_t *dst = (uint16_t *)row;

			for (int x = 0; x < c->w; x++)
				dst[x] = (src[x] >> 8 & 0xf800) | (src[x] >> 5 & 0x07e0) | (src[x] >> 3 & 0x001f);
		}
	}
	if (p->drm >= 0) {
		struct drm_mode_fb_dirty_cmd d = { .fb_id = p->fb_id };

		ioctl(p->drm, DRM_IOCTL_MODE_DIRTYFB, &d);	/* refused by some drivers: harmless */
	}
}

static void panel_close(struct panel *p)
{
	if (p->tty >= 0) {
		ioctl(p->tty, KDSETMODE, KD_TEXT);
		close(p->tty);
	}
	if (p->map && p->map != MAP_FAILED)
		munmap(p->map, p->size);
	if (p->drm >= 0) {
		struct drm_mode_destroy_dumb dd = { .handle = p->handle };

		ioctl(p->drm, DRM_IOCTL_MODE_RMFB, &p->fb_id);
		ioctl(p->drm, DRM_IOCTL_MODE_DESTROY_DUMB, &dd);
		close(p->drm);
	}
	if (p->fb >= 0)
		close(p->fb);
}

/* ---- the inputs ---- */
#define MAX_IN 16
struct input {
	int fd, index;
	int xmin, xmax, ymin, ymax;	/* 0, 0: not a touchscreen */
	int slot;
	int x, y, have_xy;
	int down, was_down, moved;
};

static struct input ins[MAX_IN];
static int n_in;

static void input_add(int fd, int index)
{
	struct input_absinfo ax = { 0 }, ay = { 0 };
	struct input *in;

	if (n_in == MAX_IN) {
		close(fd);
		return;
	}
	in = &ins[n_in++];
	memset(in, 0, sizeof(*in));
	in->fd = fd;
	in->index = index;
	if (index < 0) {		/* tests: a file of events, range 0..4095 */
		in->xmax = in->ymax = 4095;
	} else if (!ioctl(fd, EVIOCGABS(ABS_MT_POSITION_X), &ax) && !ioctl(fd, EVIOCGABS(ABS_MT_POSITION_Y), &ay) &&
		   ax.maximum > ax.minimum && ay.maximum > ay.minimum) {
		in->xmin = ax.minimum; in->xmax = ax.maximum;
		in->ymin = ay.minimum; in->ymax = ay.maximum;
	}
}

static void input_scan(void)
{
	struct dirent *e;
	DIR *d = opendir("/dev/input");

	if (!d)
		return;
	while ((e = readdir(d))) {
		char path[64];
		int index, known = 0, fd;

		if (sscanf(e->d_name, "event%d", &index) != 1)
			continue;
		for (int i = 0; i < n_in; i++)
			known |= ins[i].index == index;
		if (known)
			continue;
		snprintf(path, sizeof(path), "/dev/input/event%d", index);
		fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
		if (fd >= 0)
			input_add(fd, index);
	}
	closedir(d);
}

/* One event of one device. Returns 1 when the screens must be drawn again. */
static int input_event(struct input *in, const struct input_event *ev, struct zr_ui *ui, float height)
{
	int redraw = 0;

	if (ev->type == EV_KEY && ev->value == 1) {
		if (ev->code == KEY_VOLUMEUP)
			return zr_ui_event(ui, ZR_EV_UP, 0, 0);
		if (ev->code == KEY_VOLUMEDOWN)
			return zr_ui_event(ui, ZR_EV_DOWN, 0, 0);
		if (ev->code == KEY_POWER)
			return zr_ui_event(ui, ZR_EV_SELECT, 0, 0);
	}
	if (!in->xmax)
		return 0;
	if (ev->type == EV_ABS) {
		if (ev->code == ABS_MT_SLOT) {
			in->slot = ev->value;
		} else if (in->slot == 0) {
			if (ev->code == ABS_MT_TRACKING_ID) {
				in->down = ev->value >= 0;
			} else if (ev->code == ABS_MT_POSITION_X) {
				in->x = ev->value; in->moved = 1; in->have_xy |= 1;
			} else if (ev->code == ABS_MT_POSITION_Y) {
				in->y = ev->value; in->moved = 1; in->have_xy |= 2;
			}
		}
	} else if (ev->type == EV_SYN && ev->code == SYN_REPORT) {
		float x = (float)(in->x - in->xmin) / (float)(in->xmax - in->xmin) * ZR_W;
		float y = (float)(in->y - in->ymin) / (float)(in->ymax - in->ymin) * height;

		if (in->down && !in->was_down && in->have_xy == 3) {
			redraw = zr_ui_event(ui, ZR_EV_PRESS, x, y);
			in->was_down = 1;
		} else if (in->down && in->was_down && in->moved) {
			redraw = zr_ui_event(ui, ZR_EV_DRAG, x, y);
		} else if (!in->down && in->was_down) {
			redraw = zr_ui_event(ui, ZR_EV_RELEASE, x, y);
			in->was_down = 0;
			in->have_xy = 0;
		}
		in->moved = 0;
	}
	return redraw;
}

static volatile sig_atomic_t stop;

static void on_signal(int sig)
{
	(void)sig;
	stop = 1;
}

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}

int main(int argc, char **argv)
{
	const char *root = "", *system = "", *state = "", *essai = getenv("ZR_ESSAI");
	static struct zr_ops ops;
	static struct zr_sys sys;
	static struct zr_ui ui;
	struct zr_canvas c;
	struct panel p = { 0 };
	FILE *trace = NULL;
	long clock = 0, last_scan = -10000, last_shown = 0;
	int dry = 0, no_storage = 0, usb_open = 0, redraw = 1, eof = 0, essai_busy = 0;

	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--a-blanc"))
			dry = 1;
		else if (!strcmp(argv[i], "--sans-stockage"))
			no_storage = 1;
		else if (!strcmp(argv[i], "--usb-ouvert"))
			usb_open = 1;
		else if (i + 1 < argc && !strcmp(argv[i], "--racine"))
			root = argv[++i];
		else if (i + 1 < argc && !strcmp(argv[i], "--systeme"))
			system = argv[++i];
		else if (i + 1 < argc && !strcmp(argv[i], "--etat"))
			state = argv[++i];
		else {
			fprintf(stderr, "usage: zrecovery [--racine DIR] [--systeme DIR] [--etat DIR] [--a-blanc] [--sans-stockage] [--usb-ouvert]\n");
			return 2;
		}
	}
	if (zr_font_init(_binary_zrecovery_zpol_start, _binary_zrecovery_zpol_end - _binary_zrecovery_zpol_start)) {
		fprintf(stderr, "zrecovery: bad font data\n");
		return 1;
	}
	if (panel_open(&p) || zr_canvas_init(&c, p.w, p.h))
		return 1;
	signal(SIGTERM, on_signal);
	signal(SIGINT, on_signal);
	zr_sys_init(&sys, root, system, state);
	sys.dry = dry;
	sys.no_storage = no_storage;
	zr_sys_ops(&sys, &ops);
	zr_sys_remember(&sys);
	sys.usb_hint = usb_open;	/* tests (dry): the state the hook left; on the phone it is read from the hook */
	zr_ui_init(&ui, &ops);
	ui.usb_shell = usb_open;	/* the state the hook left, not an action */
	if (essai) {
		char path[256];
		int fd;

		snprintf(path, sizeof(path), "%s/evenements", essai);
		fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd < 0) {
			fprintf(stderr, "zrecovery: %s: %s\n", path, strerror(errno));
			return 1;
		}
		input_add(fd, -1);
		snprintf(path, sizeof(path), "%s/trace", essai);
		trace = fopen(path, "w");
	}

	while (!stop) {
		struct pollfd fds[MAX_IN];
		long now = essai ? clock : now_ms();
		int busy;

		if (!essai && now - last_scan >= 1000) {
			input_scan();
			last_scan = now;
		}
		redraw |= zr_ui_watch(&ui);	/* an installation started from the PC: its follow-up screen */
		if (redraw) {
			zr_ui_draw(&ui, &c, now);
			panel_show(&p, &c);
			redraw = 0;
			last_shown = now;
		}
		if (zr_ui_rest(&ui, now)) {	/* nobody for a minute: a black screen, and nothing drawn until a key or a finger */
			zr_ui_draw(&ui, &c, now);
			panel_show(&p, &c);
		}
		if (!essai && !ui.asleep && now - last_shown >= 30000)
			redraw = 1;		/* the battery level moves on its own */
		busy = !ui.asleep && zr_ui_busy(&ui, now);
		/* tests: let the movement end, then show; a long action that never
		 * ends in the sample tree (one started from the PC, 2026-12-14) is
		 * followed for 30 s of the test clock, then the events go on */
		if (essai && busy && ++essai_busy <= 30) {
			clock += 1000;
			redraw = 1;
			continue;
		}
		essai_busy = 0;		/* the next events may start a movement again */
		if (eof)
			break;
		for (int i = 0; i < n_in; i++)
			fds[i] = (struct pollfd){ .fd = ins[i].fd, .events = POLLIN };
		/* moving: a picture every 16 ms; still: wake up each second for new inputs and the long action */
		if (!essai && poll(fds, n_in, busy ? 16 : 1000) < 0 && errno != EINTR)
			break;
		if (busy || !essai)
			redraw |= busy;
		for (int i = 0; i < n_in; i++) {
			struct input_event ev[32];
			ssize_t n;

			if (!essai && !(fds[i].revents & (POLLIN | POLLHUP | POLLERR)))
				continue;
			n = read(ins[i].fd, ev, essai ? sizeof(ev[0]) : sizeof(ev));
			if (n <= 0) {
				if (essai) {
					eof = 1;
				} else if (n == 0 || (errno != EAGAIN && errno != EINTR)) {
					close(ins[i].fd);	/* the device went away */
					ins[i--] = ins[--n_in];
				}
				continue;
			}
			for (size_t k = 0; k < (size_t)n / sizeof(ev[0]); k++) {
				if (essai && ev[k].type == EV_MSC && ev[k].code == MSC_RAW)
					clock += ev[k].value;	/* tests: time passes with nobody at the screen */
				redraw |= input_event(&ins[i], &ev[k], &ui, zr_height(&c));
				if (trace && ev[k].type == EV_SYN) {
					fprintf(trace, "ecran=%d langue=%d shell_usb=%d mot=%s%s\n", ui.screen, ui.lang,
						ui.usb_shell, ui.word, ui.asleep ? " repos" : "");
					clock += 1000;
					redraw = 1;
				}
			}
		}
		/* the long action moves on without any input, and its journal grows */
		if (!essai && (ui.screen == ZR_S_WORK || ui.screen == ZR_S_WORKLOG) && !ui.asleep)
			redraw = 1;
	}
	if (trace)
		fclose(trace);
	panel_close(&p);
	zr_canvas_free(&c);
	return 0;
}
