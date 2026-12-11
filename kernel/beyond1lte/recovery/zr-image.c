// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * zrecovery, image variant: the same screens, drawn into files instead of the
 * phone's panel, with sample data and scripted touches and key presses. Used
 * on the build machine to check the screens against the mock-ups, and to make
 * the pictures of the documentation.
 *
 *   zrecovery-image screens DIR WIDTH HEIGHT   DIR/<lang>/<n>-<name>.ppm, six languages
 *   zrecovery-image scenario                   walks through the screens, checks each step
 *   zrecovery-image bench WIDTH HEIGHT         time to draw one screen again
 *   zrecovery-image sys ROOT SYSTEM STATE FILE what zr-sys.c reads under ROOT (a tree of sample files),
 *                                              printed, and the device screen drawn into FILE.ppm;
 *                                              SYSTEM and STATE may be ""
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#include "zr.h"

extern const uint8_t _binary_zrecovery_zpol_start[], _binary_zrecovery_zpol_end[];

/* ---- sample system ---- */

static int trace[32], traced;

static void sample_action(void *ctx, enum zr_action a)
{
	(void)ctx;
	if (traced < 32)
		trace[traced++] = a;
}

static int sample_info(void *ctx, enum zr_info what, enum zr_lang lang, char *buf, size_t size)
{
	(void)ctx;
	switch (what) {
	case ZR_I_BRAND: snprintf(buf, size, "Samsung"); break;
	case ZR_I_MODEL: snprintf(buf, size, "Galaxy S10"); break;
	case ZR_I_VARIANT: snprintf(buf, size, "SM-G973F"); break;
	case ZR_I_CODENAME: snprintf(buf, size, "beyond1lte"); break;
	/* never a real serial number or IMEI in a picture */
	case ZR_I_SERIAL:
	case ZR_I_IMEI: snprintf(buf, size, "%s", zr_tr(lang, "[lu sur l'appareil]")); break;
	case ZR_I_CPU: snprintf(buf, size, "Samsung Exynos 9820"); break;
	case ZR_I_GPU: snprintf(buf, size, "Arm Mali-G76 MP12"); break;
	case ZR_I_MEMORY_GB: snprintf(buf, size, "8"); break;
	case ZR_I_STORAGE: snprintf(buf, size, "%s", zr_tr(lang, "[marque] [référence] · UFS · [capacité réelle]")); break;
	case ZR_I_PMIC: snprintf(buf, size, "Samsung S2MPS19"); break;
	case ZR_I_CHARGER: snprintf(buf, size, "Maxim MAX77705"); break;
	case ZR_I_WIFI:
	case ZR_I_BT: snprintf(buf, size, "Broadcom BCM4375"); break;
	case ZR_I_MODEM: snprintf(buf, size, "%s", zr_tr(lang, "Samsung Shannon · [modèle lu]")); break;
	default: return 0;
	}
	return 1;
}

static size_t sample_log(void *ctx, enum zr_log_tab tab, const struct zr_log_line **lines)
{
	static const struct zr_log_line kernel[] = {
		{ "[ 0.000] Linux version 7.3.7-ztos-0.5.2", 0 }, { "[ 0.412] exynos9820: clocks ready", 0 },
		{ "[ 1.214] ufshcd: partitions found", 0 }, { "[ 1.630] s2mps19: 27 outputs", 0 },
		{ "[ 2.031] max77705: revision read", 0 }, { "[ 2.455] panfrost: Mali-G76 ready", 0 },
		{ "[ 3.102] brcmfmac: firmware loaded", 0 }, { "[ 3.870] hci_uart_bcm: firmware loaded", 0 },
		{ "[ 4.216] zrn-abox: sound card ready", 0 }, { "[ 5.402] zrn-modem: online", 0 },
		{ "[ 6.008] zrn-modem: SIM read", 0 }, { "[ 7.331] systemd: graphical target", 0 },
		{ "[ 9.118] ztmetro: slow start (2.1 s)", 1 }, { "[ 9.640] ztmetro: home screen shown", 0 },
		{ "[12.204] zsleepd: nothing keeps it awake", 0 }, { "[48.917] kernel: shutdown requested", 0 },
		{ "[49.350] systemd: clean shutdown", 0 }, { "[50.022] reboot: recovery", 0 },
	};
	static const struct zr_log_line system[] = {
		{ "systemd[1]: Reached target graphical.target", 0 }, { "ztmetro[412]: home screen shown", 0 },
	};

	/* a log longer than the screen, to scroll through */
	static struct zr_log_line longer[18 + 60];
	static char more[60][48];

	(void)ctx;
	if (tab == ZR_LOG_KERNEL) {
		memcpy(longer, kernel, sizeof(kernel));
		for (int i = 0; i < 60; i++) {
			snprintf(more[i], sizeof(more[i]), "[%2d.%03d] sample: line %d of 60", 51 + i / 10, i * 97 % 1000, i + 1);
			longer[18 + i] = (struct zr_log_line){ more[i], 0 };
		}
		*lines = longer;
		return 18 + 60;
	}
	if (tab == ZR_LOG_SYSTEM) {
		*lines = system;
		return sizeof(system) / sizeof(system[0]);
	}
	*lines = NULL;
	return 0;
}

static enum zr_job sample_state;
static const char *sample_line = "";

static enum zr_job sample_job(void *ctx, char *line, size_t size)
{
	(void)ctx;
	snprintf(line, size, "%s", sample_line);
	return sample_state;
}

static const struct zr_ops sample = {
	.info = sample_info, .log = sample_log, .action = sample_action, .job = sample_job,
	.version = "0.5.2", .version_from_system = 1, .kernel = "7.3.7",
};

/* ---- screens to files ---- */

static int write_ppm(const struct zr_canvas *c, const char *path)
{
	FILE *f = fopen(path, "wb");

	if (!f)
		return -1;
	fprintf(f, "P6\n%d %d\n255\n", c->w, c->h);
	for (size_t i = 0; i < (size_t)c->w * c->h; i++) {
		const unsigned char rgb[3] = { c->px[i] >> 16, c->px[i] >> 8, c->px[i] };

		fwrite(rgb, 1, 3, f);
	}
	return fclose(f);
}

static int screens(const char *dir, int w, int h)
{
	static const char *const codes[ZR_LANGS] = { "en", "fr", "de", "it", "es", "pt" };
	static const char *const names[] = { "1-langue", "2-avertissement", "3-accueil", "4-confirmation", "5-journaux", "6-appareil" };
	struct zr_canvas c;
	struct zr_ui ui;
	char path[512];

	if (zr_canvas_init(&c, w, h))
		return 1;
	mkdir(dir, 0755);
	for (int l = 0; l < ZR_LANGS; l++) {
		snprintf(path, sizeof(path), "%s/%s", dir, codes[l]);
		mkdir(path, 0755);
		for (int s = ZR_S_LANG; s <= ZR_S_DEVICE; s++) {
			zr_ui_init(&ui, &sample);
			ui.lang = l;
			ui.screen = s;
			if (s == ZR_S_CONFIRM) {	/* the word, two letters short: the button is still off */
				const char *word = zr_tr(l, "effacer");

				snprintf(ui.word, sizeof(ui.word), "%.*s", (int)strlen(word) - 2, word);
			}
			zr_ui_draw(&ui, &c, 0);
			zr_ui_draw(&ui, &c, 1000);	/* once the screen has come in */
			snprintf(path, sizeof(path), "%s/%s/%s.ppm", dir, codes[l], names[s]);
			if (write_ppm(&c, path)) {
				perror(path);
				return 1;
			}
		}
	}
	printf("IMAGES_OK : %d images %dx%d\n", ZR_LANGS * 6, w, h);
	return 0;
}

/* ---- scenario ---- */

static int failed;
static struct zr_canvas sc;
static struct zr_ui su;

static void check(const char *what, int ok)
{
	printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
	failed += !ok;
}

static long clock_ms;

/* Draws once everything has stopped moving. */
static void settle(void)
{
	zr_ui_draw(&su, &sc, clock_ms);
	clock_ms += 1000;
	zr_ui_draw(&su, &sc, clock_ms);
}

static const struct zr_hot *target(int id)
{
	settle();
	for (int i = 0; i < su.hots; i++)
		if (su.hot[i].id == id)
			return &su.hot[i];
	check("a touch target is missing", 0);
	return &su.hot[0];
}

static void touch_id(int id)
{
	const struct zr_hot *h = target(id);
	const float x = h->x + h->w / 2, y = h->y + h->h / 2;

	zr_ui_event(&su, ZR_EV_PRESS, x, y);
	zr_ui_event(&su, ZR_EV_RELEASE, x, y);
	settle();
}

static void key(enum zr_event ev)
{
	settle();
	zr_ui_event(&su, ev, 0, 0);
	settle();
}

static uint32_t sum(void)
{
	uint32_t s = 0;

	for (size_t i = 0; i < (size_t)sc.w * sc.h; i++)
		s = s * 31 + sc.px[i];
	return s;
}

static int scenario(void)
{
	if (zr_canvas_init(&sc, 390, 823))	/* the phone's proportions: 1440 x 3040 */
		return 1;
	zr_ui_init(&su, &sample);
	settle();
	check("starts on the language screen, in English", su.screen == ZR_S_LANG && su.lang == ZR_EN);
	touch_id(ZR_FR);
	check("touching Français selects it", su.lang == ZR_FR && su.screen == ZR_S_LANG);
	touch_id(100);
	check("OK opens the notice", su.screen == ZR_S_NOTICE);
	touch_id(1);
	check("'langue' goes back to the language screen", su.screen == ZR_S_LANG);
	touch_id(100);
	touch_id(2);
	check("'continuer' opens the home screen", su.screen == ZR_S_HOME);
	check("the USB shell is off when the recovery starts", !su.usb_shell);
	touch_id(6);
	check("the switch turns the USB shell on", su.usb_shell && traced == 1 && trace[0] == ZR_ACT_USB_SHELL_ON);
	touch_id(6);
	check("and off again", !su.usb_shell && trace[1] == ZR_ACT_USB_SHELL_OFF);
	touch_id(7);
	check("device information opens", su.screen == ZR_S_DEVICE);
	touch_id(2);
	check("and comes back", su.screen == ZR_S_HOME);
	touch_id(3);
	check("logs open on the kernel tab", su.screen == ZR_S_LOGS && su.tab == ZR_LOG_KERNEL);
	{	/* the log is longer than its box: finger, then keys */
		const struct zr_hot *box = target(3);
		const float x = box->x + 50, y = box->y + box->h - 20;
		uint32_t top = sum();

		check("the kernel log is longer than its box", su.scroll_max > 100 && su.scroll == 0);
		zr_ui_event(&su, ZR_EV_PRESS, x, y);
		zr_ui_event(&su, ZR_EV_DRAG, x, y - 150);
		zr_ui_event(&su, ZR_EV_RELEASE, x, y - 150);
		settle();
		check("dragging up scrolls the log by the same distance", su.scroll == 150 && sum() != top);
		zr_ui_event(&su, ZR_EV_PRESS, x, y);
		zr_ui_event(&su, ZR_EV_DRAG, x, y - 9000);
		zr_ui_event(&su, ZR_EV_RELEASE, x, y - 9000);
		settle();
		check("it stops at the end", su.scroll == su.scroll_max);
		zr_ui_event(&su, ZR_EV_PRESS, x, y - 300);
		zr_ui_event(&su, ZR_EV_DRAG, x, y + 9000);
		zr_ui_event(&su, ZR_EV_RELEASE, x, y + 9000);
		settle();
		check("and at the start, where the picture is the first one again", su.scroll == 0 && sum() == top);
		key(ZR_EV_SELECT);
		while (su.hot[su.focus].id != 3)
			key(ZR_EV_DOWN);
		key(ZR_EV_SELECT);
		check("power on the log box: the volume keys now scroll", su.scrolling);
		key(ZR_EV_DOWN);
		key(ZR_EV_DOWN);
		check("volume down twice: two steps down", su.scroll == 224);
		key(ZR_EV_UP);
		check("volume up: one step back", su.scroll == 112);
		key(ZR_EV_SELECT);
		key(ZR_EV_DOWN);
		check("power again: the keys move the focus again", !su.scrolling && su.scroll == 112 && su.hot[su.focus].id == 1);
	}
	touch_id(12);
	check("the crash tab is selected, from its top", su.tab == ZR_LOG_CRASH && su.scroll == 0);
	touch_id(1);
	check("copy over USB is asked of the system", trace[traced - 1] == ZR_ACT_COPY_LOGS);
	touch_id(2);
	touch_id(5);
	check("reset opens the confirmation", su.screen == ZR_S_CONFIRM && !su.word[0]);
	traced = 0;
	touch_id(2);
	check("the action button does nothing without the word", su.screen == ZR_S_CONFIRM && !traced);
	/* French keyboard: a z e r t y u i o p / q s d f g h j k l m / w x c v b n */
	{
		static const int effacer[] = { 2, 13, 13, 0, 22, 2, 3 };
		static const int effacee[] = { 2, 13, 13, 0, 22, 2, 2 };

		for (int i = 0; i < 7; i++)
			touch_id(200 + effacee[i]);
		touch_id(2);
		check("a wrong word does nothing", !strcmp(su.word, "effacee") && su.screen == ZR_S_CONFIRM && !traced);
		touch_id(3);
		check("backspace removes a letter", !strcmp(su.word, "efface"));
		for (int i = 0; i < 7; i++)
			touch_id(3);
		check("backspace on an empty word is harmless", !su.word[0]);
		for (int i = 0; i < 7; i++)
			touch_id(200 + effacer[i]);
		touch_id(200);
		check("no more letters than the word has", !strcmp(su.word, "effacer"));
		touch_id(1);
		check("cancel leaves without acting, the word is forgotten", su.screen == ZR_S_HOME && !traced);
		touch_id(5);
		check("the confirmation starts empty again", !su.word[0]);
		for (int i = 0; i < 7; i++)
			touch_id(200 + effacer[i]);
		sample_state = ZR_JOB_RUNNING;
		sample_line = "zreset: vide /var/log/journal";
		touch_id(2);
		check("the full word, then the button: one reset asked, and its screen", traced == 1 && trace[0] == ZR_ACT_RESET && su.screen == ZR_S_WORK && !su.reinstall);
		check("no way out while it runs", su.hots == 0 && zr_ui_busy(&su, clock_ms));
		sample_state = ZR_JOB_DONE;
		settle();
		check("once done, 'retour' is offered", su.hots == 1);
		touch_id(1);
		check("and leads home", su.screen == ZR_S_HOME);
		/* reinstallation: its own word */
		traced = 0;
		touch_id(4);
		check("the reinstall tile opens its confirmation", su.screen == ZR_S_CONFIRM && su.reinstall);
		for (int i = 0; i < 7; i++)
			touch_id(200 + effacer[i]);
		touch_id(2);
		check("the reset word does not start a reinstallation", !traced && su.screen == ZR_S_CONFIRM);
		for (int i = 0; i < 9; i++)
			touch_id(3);
		{
			static const int installer[] = { 7, 25, 11, 4, 0, 18, 18, 2, 3 };	/* i n s t a l l e r */

			for (int i = 0; i < 9; i++)
				touch_id(200 + installer[i]);
		}
		sample_state = ZR_JOB_RUNNING;
		sample_line = "";
		touch_id(2);
		check("'installer', then the button: one reinstallation asked", traced == 1 && trace[0] == ZR_ACT_REINSTALL && su.screen == ZR_S_WORK && su.reinstall);
		sample_state = ZR_JOB_FAILED;
		settle();
		touch_id(1);
		check("after a failure, 'retour' leads home", su.screen == ZR_S_HOME);
		sample_state = ZR_JOB_NONE;
	}
	{	/* a finger that slides away does not press */
		const struct zr_hot *h = target(1);
		const float x = h->x + 10, y = h->y + 10;

		traced = 0;
		zr_ui_event(&su, ZR_EV_PRESS, x, y);
		zr_ui_draw(&su, &sc, clock_ms);
		check("a tile under the finger is marked", su.pressed >= 0 && su.hot[su.pressed].id == 1);
		zr_ui_event(&su, ZR_EV_DRAG, x + 60, y);
		zr_ui_event(&su, ZR_EV_RELEASE, x + 60, y);
		settle();
		check("sliding off a tile does not trigger it", !traced && su.pressed < 0);
	}
	{	/* motion: a screen comes in, then stands still, identical to a plain draw */
		uint32_t still, moving;

		settle();
		still = sum();
		touch_id(7);
		touch_id(2);			/* back on the home screen, settled */
		check("after the motion the screen is exactly the plain one", sum() == still && !zr_ui_busy(&su, clock_ms));
		zr_ui_event(&su, ZR_EV_PRESS, target(7)->x + 5, target(7)->y + 5);
		zr_ui_event(&su, ZR_EV_RELEASE, target(7)->x + 5, target(7)->y + 5);
		zr_ui_draw(&su, &sc, clock_ms);
		zr_ui_draw(&su, &sc, clock_ms + 60);
		moving = sum();
		check("a third of the way, the screen is still moving", zr_ui_busy(&su, clock_ms + 60));
		zr_ui_draw(&su, &sc, clock_ms + 180);
		check("180 ms later it has arrived", !zr_ui_busy(&su, clock_ms + 180) && sum() != moving);
		clock_ms += 1000;
		touch_id(2);
		touch_id(6);
		check("the switch says it is on", su.usb_shell);
		touch_id(6);
	}
	/* keys, from a fresh home screen: volume down, power = second tile */
	zr_ui_init(&su, &sample);
	su.lang = ZR_FR;
	su.screen = ZR_S_HOME;
	traced = 0;
	key(ZR_EV_SELECT);
	check("the first key press only shows the focus", su.focus_shown && !traced);
	key(ZR_EV_DOWN);
	key(ZR_EV_SELECT);
	check("volume down then power: power off", traced == 1 && trace[0] == ZR_ACT_POWEROFF);
	key(ZR_EV_UP);
	key(ZR_EV_SELECT);
	check("volume up then power: restart", traced == 2 && trace[1] == ZR_ACT_RESTART);
	key(ZR_EV_UP);
	check("the focus wraps to the last entry", su.hot[su.focus].id == 7);
	/* German: the word needs a letter outside a-z */
	zr_ui_init(&su, &sample);
	su.lang = ZR_DE;
	su.screen = ZR_S_CONFIRM;
	{
		static const int loschen[] = { 18, 19, 11, 22, 15, 2, 25 };	/* l ö s c h e n */

		for (int i = 0; i < 7; i++)
			touch_id(200 + loschen[i]);
		check("the German word can be typed on its keyboard", !strcmp(su.word, "löschen"));
	}
	/* every word must be typeable on its language's keyboard */
	for (int l = 0; l < ZR_LANGS; l++) {
		const char *w = zr_tr(l, "effacer");
		int ok = 1;

		zr_ui_init(&su, &sample);
		su.lang = l;
		su.screen = ZR_S_CONFIRM;
		settle();
		while (*w) {
			size_t n = 1;
			int found = 0;

			while ((w[n] & 0xc0) == 0x80)
				n++;
			for (int k = 0; k < 40 && !found; k++) {
				size_t before = strlen(su.word);

				for (int i = 0; i < su.hots; i++)
					if (su.hot[i].id == 200 + k) {
						zr_ui_event(&su, ZR_EV_PRESS, su.hot[i].x + 1, su.hot[i].y + 1);
						zr_ui_event(&su, ZR_EV_RELEASE, su.hot[i].x + 1, su.hot[i].y + 1);
						if (strlen(su.word) == before + n && !strncmp(su.word + before, w, n))
							found = 1;
						else if (strlen(su.word) > before)
							su.word[before] = 0;
					}
			}
			ok &= found;
			w += n;
		}
		check(zr_lang_names[l], ok && !strcmp(su.word, zr_tr(l, "effacer")));
	}
	printf(failed ? "SCENARIO_REFUS : %d\n" : "SCENARIO_OK\n", failed);
	return failed != 0;
}

static int bench(int w, int h)
{
	struct timespec a, b;
	struct zr_canvas c;
	struct zr_ui ui;
	const int frames = 50;

	if (zr_canvas_init(&c, w, h))
		return 1;
	for (int s = ZR_S_LANG; s <= ZR_S_DEVICE; s++) {
		zr_ui_init(&ui, &sample);
		ui.lang = ZR_FR;
		ui.screen = s;
		zr_ui_draw(&ui, &c, 0);		/* the first draw also fills the characters */
		clock_gettime(CLOCK_MONOTONIC, &a);
		for (int i = 0; i < frames; i++)
			zr_ui_draw(&ui, &c, 1000 + i);
		clock_gettime(CLOCK_MONOTONIC, &b);
		printf("screen %d: %.1f ms per frame\n", s + 1,
		       ((b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6) / frames);
	}
	return 0;
}

static int sys(const char *root, const char *system, const char *state, const char *file)
{
	static const char *const names[ZR_I_COUNT] = {
		"brand", "model", "variant", "codename", "serial", "imei", "cpu", "gpu", "memory_gb",
		"storage", "pmic", "charger", "wifi", "bt", "modem",
	};
	static const char *const tabs[ZR_LOG_TABS] = { "kernel", "system", "crash" };
	const struct zr_log_line *lines;
	struct zr_ops ops = sample;
	struct zr_canvas c;
	struct zr_sys s;
	struct zr_ui ui;
	char buf[96];

	zr_sys_init(&s, root, system, state);
	s.dry = 1;		/* this tool never restarts the machine it runs on */
	zr_sys_ops(&s, &ops);
	printf("version=%s\nfrom_system=%d\nkernel=%s\n", ops.version ? ops.version : "", ops.version_from_system, ops.kernel);
	for (int i = 0; i < ZR_I_COUNT; i++)
		printf("%s=%s\n", names[i], ops.info(ops.ctx, i, ZR_FR, buf, sizeof(buf)) ? buf : "");
	printf("remember=%d\n", zr_sys_remember(&s));
	for (int t = 0; t < ZR_LOG_TABS; t++) {
		size_t n = ops.log(ops.ctx, t, &lines);

		printf("log_%s=%zu\n", tabs[t], n);
		for (size_t i = 0; i < n; i++)
			printf("log_%s:%s%s\n", tabs[t], lines[i].warn ? "!" : " ", lines[i].text);
	}
	for (int a = ZR_ACT_RESTART; a <= ZR_ACT_RESET; a++)
		ops.action(ops.ctx, a);
	if (zr_canvas_init(&c, 780, 1688))
		return 1;
	zr_ui_init(&ui, &ops);
	ui.lang = ZR_FR;
	ui.screen = ZR_S_DEVICE;
	zr_ui_draw(&ui, &c, 0);
	zr_ui_draw(&ui, &c, 1000);
	snprintf(buf, sizeof(buf), "%s-appareil.ppm", file);
	if (write_ppm(&c, buf))
		return 1;
	ui.screen = ZR_S_HOME;
	zr_ui_draw(&ui, &c, 2000);
	zr_ui_draw(&ui, &c, 3000);
	snprintf(buf, sizeof(buf), "%s-accueil.ppm", file);
	return write_ppm(&c, buf) != 0;
}

int main(int argc, char **argv)
{
	if (zr_font_init(_binary_zrecovery_zpol_start, _binary_zrecovery_zpol_end - _binary_zrecovery_zpol_start)) {
		fprintf(stderr, "zrecovery: bad font data\n");
		return 1;
	}
	if (argc == 5 && !strcmp(argv[1], "screens"))
		return screens(argv[2], atoi(argv[3]), atoi(argv[4]));
	if (argc == 2 && !strcmp(argv[1], "scenario"))
		return scenario();
	if (argc == 6 && !strcmp(argv[1], "sys"))
		return sys(argv[2], argv[3], argv[4], argv[5]);
	if (argc == 4 && !strcmp(argv[1], "bench"))
		return bench(atoi(argv[2]), atoi(argv[3]));
	fprintf(stderr, "usage: zrecovery-image screens DIR WIDTH HEIGHT | scenario | bench WIDTH HEIGHT | sys ROOT SYSTEM STATE FILE\n");
	return 2;
}
